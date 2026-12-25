package lingqu

import std.collection.*
import std.time.*

/*
 * AI 自动迁移（0.37.0）——**这是本项目的正题**，0.36.0 的「一键迁移」只是它的兜底通道。
 *
 * 两者的区别必须记牢（做反了就是把 AI 降级成"失败后给建议的顾问"）：
 *
 *   · 0.36.0 一键迁移 = **确定性流水线**：我们按固定顺序跑 8 个命令，失败就把现场问一次 AI，
 *     AI 只出建议、命令还得人来点。AI 在**边缘**。
 *   · 0.37.0 AI 自动迁移 = **agent 主循环**：目标与工具箱交给 cjh，它自己读落档、自己改代码、
 *     自己重跑，卡住了才找人。AI 在**中心**，我们是它的眼睛（落档）、手刹（预算/停止）与
 *     记录员（人工介入次数 = 验收指标 A3）。
 *
 * 所以本文件只产出三样东西（都是纯函数，可单测）：
 *   ① `buildAutoPortDirective` —— 任务书：目标 / 工具箱 / 工作循环 / 纪律 / 预算 / 何时升级给人
 *   ② `isStalled` —— 停滞判定：连续 N 次快照一模一样 → 它绕圈了，叫停比继续烧钱好
 *   ③ `autoportVerdict` / `escalationLine` —— 结论与"要人做什么"的一句话
 *
 * 判定依旧只认落档（`observeTaskStep`）：AI 说"迁好了"不算，`.lingqu/` 里写着才算。
 */

/**
 * 默认轮次预算（0.39.242：40 → 240）。
 *
 * 为什么改：任务书一直写「最多 40 轮工具调用」，而 cjh 实际被 `AUTOPORT_MIN_ITERATIONS` 抬到 120/200
 * ——**说的和实际的不一致**。2026-12-24 note-gen 实测：agent 跑到 201 轮时被 `maxIterations=200`
 * 截断，DOM storage 与首窗 url 两处还没修到，8/8 done 但真机是错误页。240 给长迁移留出余量，
 * 同时与 `AUTOPORT_MIN_ITERATIONS` 对齐（抬升下限用同一数字，不再一个说 40 一个说 120）。
 */
public let AUTOPORT_MAX_ITERATIONS: Int64 = 240

/** 默认时间预算（分钟）：到点就让 AI 收尾总结，别无限挂着 */
public let AUTOPORT_MAX_MINUTES: Int64 = 40

/**
 * 停滞判定阈值：连续多少次轮询快照完全一样就认为绕圈
 *
 * 轮询间隔 900ms，所以 6 次 ≈ 5.4 秒——比一次 LLM 思考（5–30 秒）还短。
 * 0.39.7 实测因此反复误报（agent 只是在一个长工具/一次长思考里）。
 * 20 次 ≈ 18 秒：仍能抓住"真绕圈"，但不会在正常停顿上叫停。
 */
public let AUTOPORT_STALL_POLLS: Int64 = 20

/**
 * 「正在跑一个工具」的豁免上限（秒）。
 *
 * `agentTraceBusy()` 的豁免本意是别把分钟级交叉编译误判成绕圈，但它**原先没有时间上限**：
 * 工具一旦挂死，`busy` 永远为真 ⇒ 停滞判定被永久清空 ⇒ 界面只剩「执行中 565s」，
 * 既不报停滞也不给建议。2026-11-07 实测正是这一幕：引擎的 `find /` 把工具调用挂住 565s+，
 * `trace.jsonl` 停在 `tool` 那条记录之后再无 `tool_done`，监管屏一直在"干活"里空转，
 * 用户只能自己去任务管理器里发现一个 605s CPU 的 `find.exe`。
 *
 * 300 秒的取法：正常人会等一个长编译，但不会指望单条工具跑满五分钟还不留痕。
 * 超限之后只是**恢复**停滞判定（还要再攒满 [AUTOPORT_STALL_POLLS] 次不变才报），
 * 不会立刻喊停——所以宁可设得宽一些。
 */
public let AUTOPORT_BUSY_MAX_SECS: Int64 = 300

/**
 * 单个工具调用的"豁免"是否仍然成立（纯函数）。
 *
 * 超上限即失效：之后按普通快照参与停滞判定，并在状态里带上 `busySecs`，
 * 让人看到"这个工具已经 X 秒没回音"而不是一片沉默。
 */
public func busyStillExempt(busySecs: Int64, limitSecs: Int64): Bool {
    if (limitSecs <= 0) {
        return true
    }
    return busySecs < limitSecs
}

/** 当前毫秒时钟（busy 计时用；本文件已依赖 std.time，main.cj 不必再引一遍） */
public func nowMsOf(): Int64 {
    return DateTime.now().toUnixTimeStamp().toMilliseconds()
}

/** 一次 AI 自动迁移的输入（命令层填，纯函数只读） */
public class AutoPortInput {
    public var project: String = ""
    public var projectDir: String = ""
    /** `lingqu-cli` 的绝对路径（找不到给空串——任务书会退化到"用 lingqu-cli 命令名试"） */
    public var cliPath: String = ""
    /**
     * 环境前置（0.39.242）：cargo / hdc 的绝对路径。agent 的 bash 会话 PATH 可能没有它们
     * （2026-12-24 note-gen 实测：`lingqu-cli build` 报「找不到 cargo」、deploy 报找不到 hdc，
     * agent 花多轮 find 找路径）。空串 = 没解析到 ⇒ 任务书不留假值（§4-94）。
     */
    public var cargoPath: String = ""
    public var hdcPath: String = ""
    /** 真机在不在线：决定它要不要跑 deploy/verify */
    public var device: Bool = false
    public var budget: Int64 = AUTOPORT_MAX_ITERATIONS
    public var minutes: Int64 = AUTOPORT_MAX_MINUTES
    /** 当前落档一句话一行（"扫描分析｜通过｜R=24…"），让 AI 一上手就知道从哪继续 */
    public var stateLines: String = ""
    /**
     * 作用域：`all` = 一键迁移（全自动，一路干到 verify）；
     * 其它 = 半自动（只干那一步，做完停下等人点下一步）——左侧各屏的「🤖 交给 AI」走这个。
     */
    public var scope: String = "all"
    /**
     * 本机已入库经验的摘要（`~/.lingqu/flywheel/lessons.md` → `readUserLessonsDigest`）。
     * 空串 = 还没有经验 ⇒ 任务书里**不留空节**（空标题会被读成"经验库是空的"，§4-136）。
     */
    public var knownLessons: String = ""

    public init() {}
}

/**
 * 任务书**落盘**后的开工信（纯函数，保持短消息）。
 *
 * 为什么要落文件而不是整段发过去（0.37.2 实测）：4.4 KB 的任务书单帧发过去，cjh 静默不处理
 * （`wsFrameTypes` 只有 `history_messages:1`，会话里也没有这条 user 消息）；同一状态下 9 个字的
 * 短句完全正常（`frames=5 / delta:2 / done:2`）。所以改成：
 *   ① 任务书写进**目标工程**的 `.lingqu/autoport-directive.md`（agent 的 cwd 就在那，它有 read 工具）
 *   ② 只发一条短 kickoff，让它自己去读
 * 这样对任何单帧长度上限都免疫，也符合 agent 的工作习惯（读文件比读长消息更可靠）。
 *
 * 纪律：这条 kickoff 必须**短**（<300 字），否则等于把问题搬回去——有单测钉住。
 */
public func buildAutoPortKickoff(directivePath: String): String {
    return "【灵渠 · 开工】迁移任务书已写入：`${directivePath}`（范围、工具箱、纪律、预算、收尾条件都在里面）。\n" +
        "第一步：用 read 工具把这个文件读完，然后照它开工——先跑 `resume` 看落档停在哪一步，再动手。\n" +
        "注意：只看落档判定，不要问我确认。"
}

/** 作用域的中文标题（界面按钮、任务书标题共用一份，别各写各的） */public func autoPortScopeTitle(scope: String): String {
    if (scope == "port") {
        return "规则改造"
    }
    if (scope == "deps") {
        return "依赖评估"
    }
    if (scope == "build") {
        return "交叉编译"
    }
    if (scope == "hap") {
        return "HAP 装配"
    }
    if (scope == "sign") {
        return "签名体检"
    }
    if (scope == "deploy") {
        return "真机部署"
    }
    if (scope == "verify") {
        return "真机验证"
    }
    return "全流程"
}

/** 是不是全自动（`all` 或缺省），界面据此显示"一路干到验证"还是"只干这一步" */
public func isFullScope(scope: String): Bool {
    return scope == "" || scope == "all"
}

/**
 * 指定这一步的**收尾条件**（纯函数）。
 *
 * 半自动的关键：**做完就停**，不替人决定下一步——否则"只让它改改造"会变成它顺手把
 * build/hap/deploy 都跑了，人反而失去了"逐步确认"的意义。
 */
public func autoPortScopeGoal(scope: String): String {
    if (scope == "port") {
        return "- 先读 `.lingqu/scan/<工程>.json` 与 `.lingqu/deps/<工程>.json`，弄清这工程要改什么；\n" +
            "- 规则引擎能覆盖的先跑 `port --path . --apply`（幂等、留 .bak）；\n" +
            "- 规则覆盖不到的（wry/tao 差异、平台条件代码、前端 ArkWeb 兼容层）**你改代码**；\n" +
            "- 改完用 `build --path .` 验证编得过；\n" +
            "- **做完停下**，报告：改了哪些文件、按哪条依据、哪些留给人决定。"
    }
    if (scope == "deps") {
        return "- 读 `.lingqu/deps/<工程>.json`，把\"需 patch\"和\"不可用\"分开；\n" +
            "- 能 patch 的直接写进 `Cargo.toml` 的 `[patch.*]`（钉精确版本）；\n" +
            "- 不可用的给出替代 crate 或平台限制登记建议；\n" +
            "- **做完停下**，逐条说明理由（人工决策点用 lingqu-decision 块）。"
    }
    if (scope == "build") {
        return "- 跑 `build --path .`，读 JSONL 诊断与 stderr；\n" +
            "- 改代码/改依赖/改工具链，重跑，直到 `exitCode=0` 且 `gates.passed`；\n" +
            "- 同一错误最多试 2 种修法；\n" +
            "- **做完停下**，报告最终 exit 与改动清单。"
    }
    if (scope == "hap") {
        return "- 跑 `hap --path .`，读 `entries`（arm64 库、rawfile 死资源）与 `gates.failures`；\n" +
            "- 修装配问题（白名单、资源、`lib<模块名>.so`）；\n" +
            "- **做完停下**，报告 HAP 大小与闸结果。"
    }
    if (scope == "sign") {
        return "- 跑 `sign --path .` 体检，读 `mode`（debug/release）、材料、profile 里有没有本机 UDID；\n" +
            "- 材料不全/UDID 没绑定：`sign --login`（**要人在浏览器授权一次**）→ `sign --auto --path .`" +
            "（注册设备→申请证书→申请 profile→写回 `build-profile.json5`，原文件会备份）；\n" +
            "- 需要写回 signingConfigs 时先说明理由再 `--apply`（会备份原文件）；\n" +
            "- `--login` 你替不了：**不要自己开浏览器登录 AGC 网页**，" +
            "那样拿不到本机回调的 tempToken、也不注册设备，白花一次人工介入；\n" +
            "- **别把 release 态装不上真机当成 bug 去修**（release profile 不含 device-ids，直装必被 9568322 拒，正常）；\n" +
            "- **做完停下**，给出上架前还差什么。"
    }
    if (scope == "deploy" || scope == "verify") {
        return "- 只有真机在线才做；先看 `sign` 落档的签名态；\n" +
            "- 跑那一步，把 hdc 原文关键行贴出来；\n" +
            "- **做完停下**，报告装/启/hilog 或功能清单结果。"
    }
    return ""
}

/**
 * 任务书小节的触发条件（0.39.112）。
 *
 * 为什么要给它一个"名字"而不是在单测里写死 `contains`：任务书不是所有小节都无条件出现
 * （没给 CLI 路径就没有工具箱之外的命令示范、没插真机就没有冒烟节），判"给全了没有"
 * 必须知道**这一份变体该有哪些**，否则只能靠人眼看。
 */
public let DIRECTIVE_WHEN_ALWAYS: String = "always"
/** 只有拿到 `lingqu-cli` 绝对路径时才出现（没路径时工具箱整段退化成命令名举例） */
public let DIRECTIVE_WHEN_CLI: String = "cli"
/** 真机在线才有（冒烟与移植验收的分母说明） */
public let DIRECTIVE_WHEN_DEVICE: String = "device"
/** 有落档摘要才有（"当前落档"那节，让 agent 一上手就知道从哪继续） */
public let DIRECTIVE_WHEN_STATE: String = "state"
/** 半自动作用域才有（只做一步、做完就停） */
public let DIRECTIVE_WHEN_HALF: String = "half"
/** 本机有已入库经验摘要才有（飞轮攒的经验，每轮随任务书下发，0.39.150） */
public let DIRECTIVE_WHEN_LESSONS: String = "lessons"

/**
 * 任务书的一条必备小节。
 *
 * [section] 是小节标题的**稳定前缀**：生成物里必须原样出现，所以改文案就得同步改这里，
 * 而 `docs/任务书规范.md` §3 抄的是同一份清单（单测两端都钉住，见 §4-167 同族）。
 * [why] 写清"缺了会怎样"——它是判「这一条还能不能删」的唯一依据，删条款的人先读它。
 */
public class DirectiveClause {
    public var section: String = ""
    public var when: String = ""
    public var why: String = ""

    public init(section: String, when: String, why: String) {
        this.section = section
        this.when = when
        this.why = why
    }
}

/**
 * 任务书必备小节清单——**这是任务书层的"验收判据"，不是备忘录**。
 *
 * 每一条都对应一次真实事故（§4-130 / §4-150 那一族）：工具明明有能力、任务书没写，
 * agent 就只能瞎摸，白烧一轮人工介入。所以新增能力时问的不是"要不要写进任务书"，
 * 而是"写在哪个小节、缺了会怎样"。
 */
public func directiveClauses(): ArrayList<DirectiveClause> {
    let out = ArrayList<DirectiveClause>()
    out.add(DirectiveClause("【灵渠 · AI 自动迁移任务书】", DIRECTIVE_WHEN_ALWAYS,
        "不点明这是任务书，模型会当成随便一段聊天，给完建议就停下"))
    out.add(DirectiveClause("**你是这次迁移的执行者，不是顾问。**", DIRECTIVE_WHEN_ALWAYS,
        "0.36.0 就是这么退化的：AI 只出建议，命令还得人点"))
    out.add(DirectiveClause("## 工具箱", DIRECTIVE_WHEN_ALWAYS,
        "agent 的 bash cwd 是目标工程，相对路径全失效；没有可复制的绝对路径，整条循环就断了（§4-70）"))
    out.add(DirectiveClause("## 原生 UI 能力", DIRECTIVE_WHEN_ALWAYS,
        "选文件/选目录/分享/开外部应用在 ArkWeb 里没有原生等价物，不写它就自己开浏览器或猜路径（§4-162）；" +
            "这条**无条件**给，因为桥的铁律与有没有 lingqu-cli 路径无关"))
    out.add(DirectiveClause("## 把踩到的坑记下来", DIRECTIVE_WHEN_CLI,
        "会话会被压缩，细节一压就淡；不落成笔记就等于没踩过（飞轮第 ①步的入口）"))
    out.add(DirectiveClause("**判断只认落档**", DIRECTIVE_WHEN_ALWAYS,
        "退出码 0 不等于通过（§4-63 假绿）；不写这条，它会拿\"跑完了\"当\"迁好了\""))
    out.add(DirectiveClause("## 已入库经验（跨工程，先看这里）", DIRECTIVE_WHEN_LESSONS,
        "经验只在任务书里才会被复用：技能按需读、cjh ≤1.6.18 还有技能区上限（§4-214），" +
            "不写进任务书，下个工程就从零再撞一遍同一个坑（0.39.150）"))
    out.add(DirectiveClause("## 工作循环", DIRECTIVE_WHEN_ALWAYS,
        "不给固定循环，它会跳步或反复重跑已通过的步骤，白烧轮次"))
    out.add(DirectiveClause("## 当前落档", DIRECTIVE_WHEN_STATE,
        "不给现状就会自己去猜从哪继续，通常等于重跑一遍扫描"))
    out.add(DirectiveClause("## 本次范围", DIRECTIVE_WHEN_HALF,
        "半自动不写范围，它会顺手把 build/hap/deploy 全跑了，人失去逐步确认的意义"))
    out.add(DirectiveClause("## 真机：", DIRECTIVE_WHEN_ALWAYS,
        "不说清设备在不在线，它会把\"未跑\"当成\"失败\"，或者对不存在的设备反复重试"))
    out.add(DirectiveClause("### 先证「移植做完了」", DIRECTIVE_WHEN_DEVICE,
        "D-020：A4 分母是移植项，不写清就会去替原作者逐条点业务功能，永远点不完"))
    out.add(DirectiveClause("### 业务功能冒烟", DIRECTIVE_WHEN_DEVICE,
        "不把冒烟单列，业务功能失败会被算进移植通过率（§4-63 第三态）"))
    out.add(DirectiveClause("## 纪律", DIRECTIVE_WHEN_ALWAYS,
        "平台限制≠失败、未验证≠通过、禁全盘搜索——不写就会谎报或挂死（2026-11-07 事故）"))
    out.add(DirectiveClause("## 回退纪律", DIRECTIVE_WHEN_ALWAYS,
        "2026-12-13 cc-switch 实测：agent 把 21 个文件整批撤掉，连自己改好的 19 处 ohos 门控一起扔了 ⇒ " +
            "错误从 25 反弹到 77。回退必须只退这一步，并用可数判据（门控文件数 / errorCount）复核"))
    out.add(DirectiveClause("## cfg 门控要连调用点", DIRECTIVE_WHEN_ALWAYS,
        "同轮三条 `cannot find function` 全是「定义被 cfg 掉、调用点还在」：只门控一半就会变成 E0425/E0433，" +
            "而且会把已通过的错误换成一族新的"))
    out.add(DirectiveClause("## 前端起来了但界面报错", DIRECTIVE_WHEN_ALWAYS,
        "2026-12-15 cc-switch 实测：ArkWeb 默认**不开 DOM storage** ⇒ `window.localStorage` 是 `null` ⇒ " +
            "前端 `getItem` 立刻 TypeError ⇒ React 错误边界（真机是应用自己的「界面遇到了问题」），" +
            "而 `deploy` 仍报 `pageLoaded=true`。不知道怎么开 `.domStorageAccess(true)` 就会去翻前端代码白烧轮次；" +
            "0.39.245 note-gen 补：真渲染后 scheme_handler DEBUG 洪峰 1 秒内冲爆 512KB app 缓冲把 OnPageEnd 200 挤掉，" +
            "`hilog -x | grep` 恒为 0 ⇒ 必须 aa start 前挂设备端 `hilog -e OnPageEnd` 过滤流落文件自采证据并计入诊断文件"))
    out.add(DirectiveClause("## 可写路径", DIRECTIVE_WHEN_ALWAYS,
        "2026-12-15 cc-switch 实测：`~/.cc-switch` 在鸿蒙上建目录直接 `Operation not permitted`，" +
            "setup hook 返 Err ⇒ tauri panic ⇒ panic 跨 ArkWeb/ArkTS 的 FFI 边界展开 ⇒ 进程 SIGABRT" +
            "（装得上、起得来、1 秒后消失，deploy 只报 pageLoaded=false，看着像白页）。" +
            "不写这条，agent 会去改 visible / url，永远碰不到真因。" +
            "2026-12-25 note-gen 补：`dirs::data_dir()` 在鸿蒙返 `/storage/Users/currentUser/.local/share`（不可写）⇒ " +
            "`app_data_dir()` / plugin-store / plugin-fs AppData 全失败（ArkWeb 控制台报 failed to create directory / Operation not permitted）" +
            "⇒ 修法：启动时设 `XDG_DATA_HOME`/`XDG_CONFIG_HOME`/`XDG_CACHE_HOME` 到沙箱" +
            "（鸿蒙 PC 上 `/storage/Users/currentUser/appdata/el2/base` 相当于 %APPDATA%，用户实测可读可写）"))
    out.add(DirectiveClause("## 编译节奏", DIRECTIVE_WHEN_ALWAYS,
        "同轮 632 次 bash 只编了 4 次（≈158:1），轮次烧在读源码、落档不动；" +
            "不写死「改一类编一次」，agent 会把整轮花在调查上"))
    out.add(DirectiveClause("## 插件不满足：三层适配优先于降级", DIRECTIVE_WHEN_ALWAYS,
        "外部反馈（2026-11-20）：轻易降级就丢原软件功能特性；不写清适配路径，agent 撞到无对应物的插件只会降级"))
    out.add(DirectiveClause("## 平台 API 降级落地", DIRECTIVE_WHEN_ALWAYS,
        "dbx 实测（0.39.138）：platform-api 一次报出 10 类「鸿蒙分支是空壳」，而任务书没给具体落法 ⇒ " +
            "agent 只能猜或直接登记 limit；写了代码 ≠ 功能可用（§4-191）"))
    out.add(DirectiveClause("## 鸿蒙知识库（MCP 工具）", DIRECTIVE_WHEN_ALWAYS,
        "0.39.130：cjh 已接入华为开发者知识库（searchDocuments/getDocumentsById），但任务书不写\"何时该查\"，" +
            "agent 会靠模型记忆猜 API 语义——猜错就白烧一轮编译"))
    out.add(DirectiveClause("## 交叉编译的硬前置", DIRECTIVE_WHEN_ALWAYS,
        "缺 `.cargo/config.toml` 的 `[env]` 段时 cc-rs 必然失败，不说清它会去改 Rust 源码"))
    out.add(DirectiveClause("## TLS 栈", DIRECTIVE_WHEN_ALWAYS,
        "reqwest 默认特性拉进 openssl-sys，OHOS 上必死；技能里写了也没用，症状串对不上（§4-150）"))
    out.add(DirectiveClause("## 装配 HAP 前：鸿蒙脚手架必须先生成", DIRECTIVE_WHEN_ALWAYS,
        "不写 `cargo tauri ohos init --ci`，它到 hap 这一步只会撞墙，或去全盘搜 `gen/ohos`"))
    out.add(DirectiveClause("## 签名与登录", DIRECTIVE_WHEN_ALWAYS,
        "CLI 早就有 `--login`/`--auto`，任务书没写 ⇒ agent 自己开浏览器登录，白花一次人工介入（§4-130）"))
    out.add(DirectiveClause("## 预算与收尾", DIRECTIVE_WHEN_ALWAYS,
        "不给预算它会无限挂着；不给收尾格式，人就只能读一大段散文"))
    return out
}

/** [whens] 里有没有这个条件（小工具，避免依赖 Array 的 contains 语义） */
func directiveWhensContains(whens: Array<String>, w: String): Bool {
    for (x in whens) {
        if (x == w) {
            return true
        }
    }
    return false
}

/**
 * 按触发条件筛出**这一份变体**该有的必备小节（纯函数）。
 *
 * [whens] 传 `[DIRECTIVE_WHEN_CLI, DIRECTIVE_WHEN_DEVICE, …]` 这种"这份变体满足了哪些条件"。
 * `always` 不需要传——它永远算上。
 */
public func directiveSectionsOf(whens: Array<String>): Array<String> {
    let out = ArrayList<String>()
    for (c in directiveClauses()) {
        if (c.when == DIRECTIVE_WHEN_ALWAYS || directiveWhensContains(whens, c.when)) {
            out.add(c.section)
        }
    }
    return out.toArray()
}

/**
 * [body] 里缺了哪些必备小节（纯函数）。
 *
 * 空 body 一律判"全缺"——**不许把"读不到"当成"都齐了"**（§4-136 假绿的教训：
 * 拿不到现场不是没问题）。写盘失败、文件被清空都该走这条路报出来。
 */
public func directiveGapsOf(body: String, wants: Array<String>): ArrayList<String> {
    let gaps = ArrayList<String>()
    for (w in wants) {
        if (!body.contains(w)) {
            gaps.add(w)
        }
    }
    return gaps
}

/**
 * 只看**条件性**小节（永不含 `always`）——用于断言"条件不满足时它确实不在"。
 *
 * 为什么不复用 `directiveSectionsOf`：那个函数的口径是"这一份变体该有的**全部**小节"，
 * 天然含 always；拿它去断"不在"会把每条必给小节都断成失败（0.39.112 第一版单测就这么红的，
 * 属于**测试自己错了**，不是被测代码错——这种情况必须先分清，别去改被测代码迎合测试）。
 */
public func directiveConditionalSectionsOf(whens: Array<String>): Array<String> {
    let out = ArrayList<String>()
    for (c in directiveClauses()) {
        if (c.when != DIRECTIVE_WHEN_ALWAYS && directiveWhensContains(whens, c.when)) {
            out.add(c.section)
        }
    }
    return out.toArray()
}

/**
 * 迁移任务书（纯函数）。
 *
 * 写这份文本有三个"必须"：
 *   ① 必须说清**它是执行者不是顾问** —— 否则模型会给建议然后停下等确认（0.36.0 就是这么退化的）
 *   ② 必须给**可复制的工具路径** —— 它跑不动 `lingqu-cli` 时整条循环就断了
 *   ③ 必须给**纪律与预算** —— 平台限制不算失败、未验证不算通过、同样错误最多两个修法
 */
public func buildAutoPortDirective(inp: AutoPortInput): String {
    let budget = if (inp.budget > 0) { inp.budget } else { AUTOPORT_MAX_ITERATIONS }
    let minutes = if (inp.minutes > 0) { inp.minutes } else { AUTOPORT_MAX_MINUTES }
    let full = isFullScope(inp.scope)
    let title = autoPortScopeTitle(inp.scope)
    var d = "【灵渠 · AI 自动迁移任务书】"
    if (full) {
        d += "（全流程）\n\n"
    } else {
        d += "（半自动：只做「${title}」这一步）\n\n"
    }
    // 0.39.172：给 agent 的绝对路径一律用正斜杠——bash 会把未加引号的反斜杠当转义吃掉
    // （现场：`C:\Users\…\lingqu-cli.exe` → `C:Users…: command not found`，exit 127）。
    d += "工程：`${inp.project}`　目录：`${bashPathOf(inp.projectDir)}`（你的工作目录就是这里；" +
        "任务书里的路径都是 `C:/…` 正斜杠形式，照抄即可）\n\n"
    d += "**你是这次迁移的执行者，不是顾问。** 自己读落档、自己改代码、自己重跑工具，"
    d += "直到落档证明迁完；不要输出\"建议你执行…\"然后停下等人。\n"
    d += "人只在你明确要求时才介入——每次介入都算一次人工干预，验收指标是 **≤5 次/应用**。\n"
    // 0.39.242（2026-12-24 note-gen 实测）：任务书 48 KB / 328 行，而 cjh 每条工具结果会被截到
    // 6000 字（tool_result_max_chars）⇒ 整份 read_file 要读 8 次以上，上下文一压缩还得重读
    // （本轮任务书被读 56 次 / trace 里 97 行）。给「怎么读」的指引：按节读、读过的别重读。
    d += "**读法（先看这条）**：本文件约 300+ 行、~48 KB，而 cjh 的单条工具结果会被截到 6000 字 ⇒ " +
        "**不要整份 read_file / cat**（要 8 次以上，上下文一压缩还得重读）。" +
        "先 `grep -n '^## ' .lingqu/autoport-directive.md` 拿目录，再 " +
        "`sed -n '起,止p' .lingqu/autoport-directive.md` 只读当前需要的那一节；读过的节不要重读。\n\n"

    d += "## 工具箱（在 bash 里直接调用；每条命令都会打印 JSON 并把结果落到 `.lingqu/`）\n"
    if (inp.cliPath.size > 0) {
        d += "```bash\n" + inp.cliPath + " resume --path .     # 先看停在哪一步\n" +
            inp.cliPath + " scan   --path .     # 扫描画像\n" +
            inp.cliPath + " deps   --path .     # 依赖矩阵\n" +
            inp.cliPath + " port   --path . --apply   # 规则改造（会改源码，逐文件留 .bak，可回滚）\n" +
            inp.cliPath + " build  --path .     # 交叉编译（--verifyOnly 只比前端指纹）\n" +
            inp.cliPath + " hap    --path .     # 装配 HAP\n" +
            inp.cliPath + " sign   --path .     # 签名体检（mode / 材料 / profile 有没有本机 UDID）\n" +
            inp.cliPath + " sign   --login      # AGC 登录（浏览器授权一次，必须人配合）\n" +
            inp.cliPath + " sign   --auto --path .  # 自动签发：注册设备→证书→profile→写回 build-profile\n" +
            inp.cliPath + " deploy --path .     # 真机装启 + hilog\n" +
            inp.cliPath + " probe  --path . --auto --max 8   # " +
            "**自动验证**：自己去版面枚举能点的文本，逐个点、逐个比对、逐个落档\n" +
            inp.cliPath + " probe  --path . --feature <功能名> --click-file <按钮文本文件>   # " +
            "真机点一下再判定（写 .lingqu/verify/<工程>.probe.json）\n" +
            inp.cliPath + " probe  --path . --event <事件名> --click-file <按钮文本文件> --expect-log-file <期望日志行文件>   # " +
            "验「后端事件回投」：点一次触发事件、日志出现那一行才算 pass（写 `event:<事件名>`，verify 据此判 pass）\n" +
            inp.cliPath + " probe  --path . --event <事件名> --trigger <restart|launch|deeplink|shell|observe> --expect-log-file <期望日志行文件>   # " +
            "点不出来的事件（deep link 配 `--uri-file`、启动/重启窗口显隐、外部 shell 动作）走非点击触发；证据同样只认日志行\n" +
            inp.cliPath + " verify --path .     # 采证 + 功能清单 + 可用率（会优先采用 probe 的结论）\n" +
            inp.cliPath + " report --path .     # 三段式报告\n```\n"
        d += "（**路径照抄上面的 `C:/…` 正斜杠形式**：bash 会把未加引号的反斜杠当转义吃掉，" +
            "`C:\\Users\\…` 会变成 `C:Users…` 然后报 `command not found`；路径里有空格时再整条括上双引号。）\n"
    } else {
        d += "```bash\nlingqu-cli resume --path .\nlingqu-cli scan --path .\n```\n"
        d += "（`lingqu-cli` 不在 PATH 里的话，让应用帮你定位，或直接读 `.lingqu/` 落档做判断。）\n"
    }
    // 0.39.174（用户实测）：agent 为了读状态自己写了一段 python 解析落档，脚本里 `len(None)` 直接炸
    // （exit code 1 / `TypeError: object of type 'NoneType' has no len()`），它随后判定"无法再推进"
    // 结束了整轮，人只看到「为什么停：模型自己结束了这一轮」。`resume` 早就把 8 步解析好了——
    // 这条必须写进任务书（§4-130：能力已有、说明书没给 = agent 只能瞎摸）。
    d += "**读状态先跑 `resume`**：它已经把 8 步的结论、下一步、每步 summary 解析成 JSON 了，" +
        "别自己写解析脚本。确实要自己解析落档时，字段**可能缺省或为 null**（某步没跑过时尤其如此）：" +
        "一律先 `(x or [])` / `(x or '')` 再 `len()`——`len(None)` 会让整条命令 exit 1，" +
        "而这一炸往往就是本轮停下来的原因。\n"
    // 0.39.242（2026-12-24 note-gen 实测）：agent 的 bash 会话 PATH 里没有 cargo / hdc
    // ⇒ `lingqu-cli build` 报「找不到 cargo（不在 PATH？可用环境变量 LINGQU_CARGO 指定）」、
    // deploy 找不到 hdc，agent 花好几轮 find /d -name hdc.exe 找路径。把绝对路径直接递到手上。
    if (inp.cargoPath.size > 0 || inp.hdcPath.size > 0) {
        d += "**环境前置（bash 里 PATH 可能没有这些；先 export 再跑 CLI，别 find 找路径）**：\n"
        if (inp.cargoPath.size > 0) {
            d += "- cargo：`export LINGQU_CARGO=\"${inp.cargoPath}\"`（`build` 报「找不到 cargo」时先 export 这一行）；\n"
        }
        if (inp.hdcPath.size > 0) {
            d += "- hdc：`\"${inp.hdcPath}\" list targets`（deploy/probe 自己会找它，不用传；只有手工 `hdc shell` 时用这条绝对路径）；\n"
        }
    }
    // 0.39.108（AGENTS §4-130 的教训）：**能力已经有、说明书没给 = agent 只能瞎摸**。
    // 「原生 UI 能力」这一类缺口重复率极高（选文件/选目录/分享/相册/打开外部应用），而它撞出来的
    // 第一反应往往是"自己开个浏览器/自己猜路径"，白烧一轮人工介入。顺序、铁律、验证三步写死在这里；
    // 细节（桥骨架、三种返回值形态、picker 的 uri 授权语义）在技能 references/native-ui-bridge.md。
    // 命令名兜底：这一段是**无条件**出现的，而 `inp.cliPath` 在定位不到时是空串——
    // 直接拼进去会产出 `` ` hap --path .` ``（程序名丢了），agent 照着跑必然 "command not found"。
    // 与「工具箱」那节同一个口径：退化成命令名，让它自己去找（§4-94：不许出现看起来像命令的假值）。
    let cliRef = if (inp.cliPath.size > 0) { inp.cliPath } else { "lingqu-cli" }
    d += "\n## 原生 UI 能力（选择文件/目录、分享、打开外部应用）\n"
    d += "`verify` 的 `platform-api` 项里若出现「鸿蒙侧是空壳」（`None` / `Err(\"当前平台不支持…\")`），"
    d += "指的是桌面侧用了 `rfd::FileDialog` / `explorer` / 系统分享这类**原生 UI**。ArkWeb 里没有原生对话框，"
    d += "只能由 ArkTS 拉起系统 UI、Rust 通过 NAPI 桥请它动手。细则见 "
    d += skillRefPointerFor("native-ui-bridge") + "（**先读它再动手**）。铁律（逐条对一遍）：\n"
    d += "1. **线程**：Tauri 命令在 IPC 线程跑，`get_main_thread_env()` 只有主线程有值 ⇒ "
    d += "必须 `app.run_on_main_thread(...)` 投递后再调桥；\n"
    d += "2. **uri ≠ 路径**：Picker 返回 `file://docs/…` 的 **uri**，授权只在 uri 通道生效、"
    d += "**不覆盖 `std::fs` 的裸路径读写**。选文件要拷进沙箱再回传；选目录要**探一次可写**"
    d += "（建目录+探针写+删探针），不可写回落 `files/downloads` 并把真实落点交回界面；\n"
    d += "3. **要返回值就别 fire-and-forget**：写一次性结果文件（先 `.tmp` 再 rename）+ Rust 轮询读取。\n"
    d += "4. **路径类 API 别信返回值**：`app_data_dir` / `app_local_data_dir` / `app_log_dir` 在鸿蒙上"
    d += "**不报错但返回桌面风格路径**（`/storage/Users/…`），后续 `create_dir_all` 必然 EPERM"
    d += "（真机症状：点「打开日志目录」提示「Open Directory failed，没有权限」——**命令在到桥之前就失败**，"
    d += "hilog 里当然也没有桥日志）⇒ 一律固定落 `/data/storage/el2/base/files`，日志用其下 `logs/`"
    d += "（与 log 插件的 `TargetKind::Folder` 落点一致）。\n"
    d += "5. **无等价物的动作要降级而不是留空**：如「在文件管理器中定位某个文件」（`reveal_item_in_dir`）"
    d += "鸿蒙没有公开能力 ⇒ 降级为打开父目录并登记 limit，**别在鸿蒙分支写 `None`**。\n"
    // 2026-11-24（dbx 真机，0.39.138 那一轮）：这两条是"能力已经有、说明书没给"的典型——
    // 桥写完了、前端却没走到；以及"改了 capability 还一直被 ACL 拒"。细节在技能
    // `native-ui-bridge.md` §2.2–2.3，但**不写进任务书等于它读不到**（§4-130/§4-150）。
    d += "6. **前端实际调的是插件的 JS API 时，要补一个「同名插件 shim」**：若前端写的是 "
    d += "`import(\"@tauri-apps/plugin-<x>\")`，而鸿蒙侧为了避开桌面依赖把该插件**整插件排除**（"
    d += "`[target.'cfg(not(target_env = \"ohos\"))'.dependencies]`），这条 IPC 在鸿蒙上**根本不存在**——"
    d += "点击在 JS 层就失败，异常还常被上层 catch 成「用户取消」，**桥日志一行都不会有**。"
    d += "正解是注册**同名插件**转调你自己的平台实现，**三处必须一起对上**："
    d += "① 插件名与命令名（如 `Builder::new(\"dialog\")` + `open`/`save`）；② `build.rs` 里 "
    d += "`tauri_build::InlinedPlugin::new().commands(&[\"open\", \"save\"])`（生成 `allow-*` 权限）；"
    d += "③ `capabilities/*.json` 放行 `dialog:allow-open` / `dialog:allow-save`。"
    d += "**先核对前端到底走哪条路**（`grep -rn \"@tauri-apps/plugin-\" <前端>`），再决定补 shim 还是改成自家命令；"
    d += "`verify` / `diagnose` 的 **R2-PORT-017** 会把「Rust 侧调了桥、ArkTS 侧没有同名分发器」逐条点名，照着它补。\n"
    d += "7. **被 `Command plugin:<x>|<y> not allowed by ACL` 拒时，别只改 JSON 就说修好了**："
    d += "ACL 是**编译期**算好并烘进二进制的（codegen 阶段），改完 `capabilities/*.json` 若没有真正重跑 "
    d += "build script，二进制里就是**旧 ACL**——表现与「白名单写错了」一模一样，而 "
    d += "`gen/schemas/capabilities.json` 看着全对。顺序：① 先比对**实际窗口 label** 与 capability 的 "
    d += "`windows` 通配（改过窗口 `label` 的工程必须同步改白名单；hilog 里 `web_tag:` 就能看到真实 label）；"
    d += "② 仍被拒就 `touch src-tauri/build.rs`（或 `cargo clean -p <应用crate>`）再重编，"
    d += "别反复改同一份 JSON；③ 还没结论就用带 `debug-assertions` 的构建拿 `resolve_access_message` 的明细——"
    d += "它会点名是 window / webview / origin 哪一维没匹配上。**判据**：`.so`/`main.exe` 里能看到 "
    d += "`allow-open` 串只证明**权限生成过**，不证明**编进去的 ACL 是这一版**。\n"
    d += "**验证三步缺一不可**：`cargo build`（桌面别弄坏）→ "
    d += "`cargo build --target aarch64-unknown-linux-ohos --release` → "
    d += "`" + cliRef + " hap --path .`（**只有 hvigor 会编译 `.ets`**，"
    d += "前两步全绿而 `.ets` 少个 import，真机上点了就是不弹框）。\n"
    d += "**别自己开浏览器、别猜路径**：要人操作就用 `lingqu-decision` 说清要人做什么。\n"
    // 0.39.185（HuLa 实机白屏）：0.39.180 把 `Name mismatch` 当归因，**已被实测推翻**——
    // 同一份"能跑"的 .so 也照报那句，应用照样起得来（`ps -A` 有主/render 两进程）。
    // 任务书按"隔离 + beacon"写，别再让 agent 顺着模块名跑偏。
    d += "**界面白屏 / 起来即退，按这个顺序查（别信 hilog 里的模块名告警）**：\n" +
        "1. **隔离**：把上一版能跑的 `.so` 换进 `gen/ohos/entry/libs/arm64-v8a/` 重装配装机——" +
        "能跑 ⇒ 问题在**新编的 .so**；不能跑 ⇒ 才查 HAP / ArkTS / 配置 / 签名；\n" +
        "2. **打点**：在 `mobile_entry_point` 所在函数第一行与 builder/setup 各步落 beacon，" +
        "**必须先 `create_dir_all`**——新装应用的 `/data/storage/el2/base/files` 可能不存在，" +
        "`OpenOptions::create` 不建父目录会静默失败，于是「没有 beacon 文件」会被误读成「入口没跑」；\n" +
        "3. **读**：`hdc file recv -b <bundle> files/beacon.log`（三方 shell 读不到沙箱，别用 cat）。\n" +
        "**算了**：`hilog` 的 `app module: Name mismatch` 是**告警**（不少系统应用都报），别拿它当归因；" +
        "`verify` 的 launch 项（0.39.181 起）只认 `OnPageEnd httpStatusCode:200`，没捕到就不算通过。\n"
    // 0.39.179（用户问「devecocli 沉淀了吗」）：它早就写在技能 references 里，但**任务书没写**
    // ⇒ agent 不会主动去读技能，等于不知道有这个工具（§4-130 同族：能力在、说明书没给 = 只能瞎摸）。
    d += "**备用工具 `devecocli`**（HarmonyOS 官方工具集 CLI，`@deveco/deveco-cli`）：`devecocli build` 打 HAP、" +
        "`devecocli run --device <serial>` 构建+安装+启动、还能查官方文档与设备日志。" +
        "它**不在你继承的 PATH 上**，用绝对路径 `\"$APPDATA/npm/devecocli.cmd\"`（装法与子命令见技能 " +
        "`references/cli-and-selfcheck.md`）。\n" +
        "分工：**优先**用本项目的 `hap` / `deploy`（已封装 hvigor + hdc，落档齐全、闸门可查）；" +
        "只在它们卡住时（`00308018`、ohpm 异常、`hdc install` 报错）才用 devecocli 交叉验证——" +
        "**别拿 devecocli 替代落档**，判断仍只认 `.lingqu/`。\n" +
        // 2026-12-06 用户实测：agent 一调 devecocli 就弹 `http://localhost:<随机端口>/callback`，
        // 而那是它自己的 OAuth 回调（命令退出后端口即关 ⇒ 页面必然"拒绝连接"），只会干扰判断。
        // 登录/签名在我们的 `sign --login` / `sign --auto` 里，不能借 devecocli 绕。
        "**禁止**用 devecocli 做登录、签名、建工程或装依赖：它需要认证时会打开 " +
        "`http://localhost:<随机端口>/callback`，那**不是**可点的登录页（命令退出后端口已关，必然「拒绝连接」），" +
        "看到就关掉、别照着它去填任何东西。登录/签名只走 `lingqu-cli sign --login` / `sign --auto`，" +
        "建工程只走 `cargo tauri ohos init --ci`。\n\n"

    // 0.39.55：让 agent **自己把踩的坑写下来**。它的文字汇报会留在会话里，而会话会被压缩
    // （实测"21/24/30 条早期消息 → 摘要"），细节一压缩就淡；落成文件才留得住、才能进报告与技能库。
    //
    // 注意：内容必须走 **`--body <文件>`**，不能写进命令行参数：仓颉程序在 Windows 上接不了非 ASCII 的
    // argv（`Invalid unicode scalar value`，见 AGENTS §4-119），而经验内容天然是中文。
    if (inp.cliPath.size > 0) {
        d += "\n## 把踩到的坑记下来（**必做**，只记真发生过的）\n"
        d += "某一步**重试 ≥2 次才通**、或**换了方案才通**、或撞到与平台相关的坑时，立刻追加一条。\n"
        d += "内容写进 JSON 文件再交给命令（**别把中文写进命令行参数**——Windows 上 argv 过不了非 ASCII，"
        d += "会直接抛 `Invalid unicode scalar value`）：\n"
        d += "```bash\n"
        d += "cat > .lingqu/note-in.json <<'EOF'\n"
        d += "{\"title\":\"一句话标题\",\"symptom\":\"看到的报错/现象\",\"cause\":\"你判断的根因\"," +
            "\"repro\":\"复现命令或落档位置\",\"fix\":\"你实际怎么修好的\"}\n"
        d += "EOF\n"
        d += inp.cliPath + " notes --action append --path . --body .lingqu/note-in.json\n"
        d += "```\n"
        d += "（同标题只累加次数，不会重复堆；写进 `.lingqu/notes/<工程>.md`，报告里会引用。）\n"
        d += "**别记「我猜可能」的东西**——只记你亲手验证过的。\n\n"
    }
    d += "\n**判断只认落档**：`.lingqu/<步骤>/<工程>.json` 里的判定字段才算数，退出码为 0 不等于通过。\n"
    d += "日志在 `.lingqu/<步骤>/<工程>.log`；失败先读它的最后 40 行，再动手。\n\n"

    // 0.39.150：飞轮攒的经验要**立刻复用**，否则"跨工程累积"只是写在文档里的一句话。
    // 通道比较过三条（技能 / 用户级指纹 / 任务书），只有任务书靠得住——见 flywheel.cj 顶部注释。
    // 限条数与限字节在 `lessonsDigestOf` 里：任务书越长越危险（0.37.2 实测 4433 字单帧被 cjh 静默丢弃）。
    if (inp.knownLessons.size > 0) {
        d += "## 已入库经验（跨工程，先看这里）\n"
        d += "下面是本机历次迁移**已经入库**的经验摘要（`~/.lingqu/flywheel/lessons.md`，每轮随任务书重发，"
        d += "共 ${lessonsDigestCountOf(inp.knownLessons)} 条）。**撞到同类症状先按这里的修法做**，别从零试错；"
        d += "条目末尾的「入库」是它在规则/指纹/技能里的位置，要细节再查那一处。\n"
        d += inp.knownLessons
        d += "（这些已经进过认知层，**不用再归档一次**。）\n\n"
    }

    d += "## 工作循环（照顺序做，别跳步、别重复跑已通过的步骤）\n"
    d += "1. `resume` 定位当前步骤；\n"
    d += "2. 跑那一步 → 读落档与日志 → 判定过没过；\n"
    d += "3. **没过就你动手修**：Cargo.toml、Rust 源码、前端、`src-tauri/gen/ohos` 的配置都算你的活；"
    d += "改完重跑那一步；\n"
    d += "4. 同一个失败**最多试 2 种不同修法**，还不过就换思路，或升级给人；\n"
    d += "5. 循环到 `verify` 落档，或用完预算。\n\n"

    if (inp.stateLines.size > 0) {
        d += "## 当前落档（灵渠刚读的，别重复造）\n```text\n${inp.stateLines}\n```\n\n"
    }
    if (!full) {
        // 半自动：把范围与收尾条件写清楚——做完就停，不替人决定下一步
        d += "## 本次范围：**只做「${title}」这一步**\n"
        d += autoPortScopeGoal(inp.scope) + "\n"
        d += "**做完就停**：不要顺手把后面的步骤也做了，下一步由人点。\n\n"
    }
    d += "## 真机：" + (if (inp.device) { "在线 —— `deploy` / `verify` / `probe` 都要跑，装不上先看签名态\n" }
        else { "**不在线** —— 跳过 deploy/verify/probe（落档会是\"未跑\"，如实报告即可，别当成失败）\n" }) + "\n"
    // 2026-11-27 用户实测（无线调试 192.168.3.13:46163）：真机明明连着，agent 却去拉
    // `D:\...\tools\emulator\Emulator.exe`。两层原因：① 工具侧一度只认 `list targets -v`，而它
    // 偶发只列 COM1/COM2 ⇒ 判成"没有设备"；② 任务书没写设备优先级，它就自创了这条路。
    // 第 ① 层已由 mergeHdcTargetsTextOf + LINGQU_DEVICE 修掉；这里是第 ② 层。
    // 用户当场纠正过：**不要禁用模拟器**——真机拿不到时，模拟器兜底比"什么都不做"有价值；
    // 要管的是"顺序"和"结论口径"：真机优先，用模拟器必须标明非真机、真机项仍记未测。
    d += "**设备优先级：真机 > 模拟器（兜底）。**\n"
    d += "1. 先认真机：`hdc list targets`（有时只有它在列——`-v` 偶发只给 COM1/COM2 串口噪声）；\n"
    d += "2. 人给了地址就连一次：`hdc tconn <ip:port>`（人也可用 `LINGQU_DEVICE=<ip:port>` 起应用，工具自动连）；\n"
    d += "3. **确实一台真机都没有**（两条 hdc 都空、tconn 也不成）时，才可以用 DevEco 模拟器兜底；\n"
    d += "   用了就必须在结论里标明「模拟器：<镜像/设备名>，非真机」，且**不许据此把「真机可用」判成通过**——\n"
    d += "   真机项仍记「未测」。模拟器跑通能证明的是「装得上 / 起得来 / 渲染得出」，不是「在真机上可用」。\n"
    d += "**聊天窗口里给的地址不会自己生效**：聊天文字既不改 `hdc` 的连接，也不进你的工具；"
    d += "要人做的事只有 `hdc tconn <ip:port>`（或 `LINGQU_DEVICE`）。"
    d += "连不上、也没有模拟器可用时，用 `lingqu-decision` 把「请先连真机：`hdc tconn <ip:port>`」交回给人，"
    d += "然后按\"不在线\"如实收尾。\n\n"
    if (inp.device) {
        // D-020：**A4 的分母是移植验收项**（装得上/起得来/渲染得出/前端资源进包/通道通/平台能力有落地），
        // 不是原应用那上百条业务功能。逐条点业务功能永远点不完，缺网/缺配置也必然过不了，
        // 那不属移植职责——所以这里只要求**移植项有结论**，业务功能点按降为可选冒烟。
        d += "### 先证「移植做完了」，再谈业务功能（别把时间花在替原作者点按钮上）\n"
        d += "移植该负责的事只有这几类：**装得上、起得来、界面渲染得出、前端资源进包、IPC 与事件通道通、"
        d += "命中的平台 API 有落地的等价实现**。这些都在 `.lingqu/verify/<工程>.json` 里（`category=transplant`），"
        d += "**它们才进 A4 分母**。\n"
        d += "**原应用自己的业务功能（`category=business`，如 start_download / ai_json_request）不要求逐条验证**："
        d += "没有网络、没有密钥、没有登录，它们本来就跑不起来，那说明不了移植好坏。\n\n"
        d += "### 业务功能冒烟（可选，`--max` 给 3 就够）\n"
        d += "想确认壳没接错，可以顺手点几个，但**不要为它烧轮次**：\n"
        d += "```bash\n"
        d += cliRef + " probe --path . --auto --max 3    # 自动点 3 个候选，结论落 .probe.json（单列，不计分）\n"
        d += "```\n"
        d += "- 判据是**版面变化**：点后冒出新的实质文本 → `pass`；点了没动静 → 记 `unknown`（分不清没点中还是真无响应，"
        d += "不许直接判 fail 拉低数字）；\n"
        d += "- 结论写进 `.lingqu/verify/<工程>.probe.json` 的 `smoke` 单列，**不进移植通过率**，你**不用**手写这个文件；\n"
        d += "- 探针是你在做实验，**不计人工介入**（A3）；\n"
        d += "- 想点名探某一个，用 `--feature <命令名> --click-file <含中文按钮文本的文件>`"
        d += "（中文一律写文件，别塞命令行参数——Windows argv 过不了非 ASCII）；\n"
        d += "- **别为凑数硬点**：需要前置现场（例：取消下载要先有\"下载进行中\"）、需要滚动或跨窗口才看得见的节点，"
        d += "如实记「未测」并写清缺什么现场；一轮 3~8 个候选足够说明壳接没接上；\n"
        d += "- 点不动先分清是**壳没接**（该命令在 OHOS 分支是空实现）还是**真崩了**："
        d += "看源码里那条命令的 OHOS 分支，别反复试点。\n\n"
    }

    d += "## 纪律（说错一句就露馅）\n"
    // 0.39.206（R-1）：三件事以前只笼统写"落经验（或 diagnose）"，实测 agent 只做到一半——
    // 写经验有、未命中台账空、PR 草稿 0 件，界面上看不出缺了哪件（R-1 判据要求"三件事全发生"）。
    // 现在逐条点名，并各给"落档在哪、怎么证明"。
    d += "- **飞轮三件事，每件都要落到盘上（R-1 判据）**：\n"
    d += "  ① **写经验**（撞坑/走通非显然路径时）：`lingqu-cli notes --action append --path . " +
        "--rule <规则号或指纹号> --body-file <UTF-8 文件>` ⇒ 落 `.lingqu/notes/<工程>.md`；\n"
    d += "  ② **记未命中**（`diagnose` 命中 0 条时，先记再补指纹）：`lingqu-cli diagnose --path . " +
        "--logPath <日志文件>` ⇒ 落 `.lingqu/diagnose/misses.jsonl`（一条一行）；\n"
    d += "     **参数别混**：`--log` 收日志**正文**，`--logPath` 收日志**文件**；传错只会「命中 0 条」而不报错；\n"
    d += "  ③ **收口贡献**（一轮结束时）：默认 `lingqu-cli notes --action archive --to user` 并入本机经验本；\n"
    d += "     想让公共仓也受益就 `--to repo` 再 `lingqu-cli pr --path .` ⇒ 落 `.lingqu/pr/<工程>/` 草稿；\n"
    d += "  **一轮跑完 `.lingqu/notes/`、`.lingqu/diagnose/misses.jsonl`、`.lingqu/pr/` 三样全空 = 飞轮没转**（2026-11-19 实测：EcoPaste 连撞 4 次坑、三目录全空），界面上会点名缺哪件。\n"
    d += "- **每撞一次坑，先落经验再重试**：失败后第一件事是上面 ① 或 ②，然后再动代码/重跑。\n"
    d += "- **`build` 长时间没输出先看是不是在下载依赖**：`rustc.exe` 一个都没起、cargo CPU 近 0、\n"
    d += "  `registry/cache` 不涨 ⇒ 是 crates.io（Fastly）卡了，**不是工具挂死**。先等 2~3 分钟，\n"
    d += "  仍不动就配国内镜像（`R2-PORT-008` 生成的 `.cargo/config.toml` 已默认带 rsproxy）\n"
    d += "  或设代理后重跑；**别把它诊断成代码问题**，也别对同一网络原样重试。\n"
    d += "- **平台限制 ≠ 失败**：鸿蒙没有的能力登记为限制，不算 bug，更不许写\"已修复\"；\n"
    d += "- **未验证 ≠ 通过**：没证据的项写 unknown；\n"
    d += "- 改代码前先 `git status` 看看工作区；**别动与迁移无关的文件**；\n"
    d += "- 真机装不上先看 `.lingqu/sign/<工程>.json` 的签名态与 `## 签名与登录` 那节的对照表：" +
        "release 态装不上是正常的（profile 不含 device-ids），UDID 没绑定则要人登录一次；\n"
    // 2026-11-27：设备判成"不在线"时 agent 去找模拟器（用户当场质问"说了几遍真机已连"）。
    // 用户随后纠正：模拟器不该被禁用，它是最后兜底；要管的是顺序与结论口径。
    d += "- **设备优先级：真机 > 模拟器（兜底）**。有真机时只用真机；确认没有真机时才可用模拟器，"
    d += "且结论必须标注「模拟器，非真机」、真机项按未测处理——别把模拟器跑通写成「真机可用」；\n"
    d += "- 不确定就先用 `git stash` 或用我们 `.lingqu` 里的备份兜底，再重试；\n"
    // 2026-11-07 实测事故：agent 为找 `gen/ohos` 跑了 `find / -maxdepth 6 -type d -name ohos
    // -path "*gen*"` 全盘扫描，把整轮工具调用挂死 565s+（孤儿 find 累计 CPU 605s），
    // 迁移就此停住。脚手架位置是**确定的**，没有就是没有——不许拿全盘搜索去碰运气。
    d += "- **禁止全盘搜索**（`find /`、`dir /s C:\\`、`Get-ChildItem -Recurse` 扫盘符根都算）：\n"
    d += "  命令一律在**本工程目录内**执行（工作目录就是工程根，用相对路径或 `.` 即可）；\n"
    d += "  要找脚手架只有两处：`<工程>/gen/ohos` 与 `<工程>/src-tauri/gen/ohos`；"
    d += "两处都没有就**如实报告缺脚手架**，并写明生成命令是 `cargo tauri ohos init --ci`"
    d += "（见「装配 HAP 前：鸿蒙脚手架必须先生成」），不要满盘搜、不要换个盘再搜；\n"
    // 2026-12-04 HuLa 实测：界面停在启动页被上一轮误判成"多窗口没打通"，白查一轮；
    // 真因是首次初始化需要登录失败、启动页的 await 永不返回。取证靠沙箱里的应用日志文件
    // （hilog 里没有 ArkWeb 的 console.log）。
    d += "- **界面停在启动页先分清卡在哪**：进度条已到 100% 却还在转 ⇒ 卡的是 `await init`（不是组件 import、\n"
    d += "  更不是多窗口）。`hilog` 里**没有** ArkWeb 的 `console.log`，取证要取应用自己的日志文件：\n"
    d += "  `hdc file recv -b <bundle> /data/storage/el2/base/files/logs/<name>.log ./app.log`；\n"
    d += "  「业务初始化要登录」不算移植缺陷（移植项只认装得上/起得来/渲染得出）；\n"
    // 托盘优先的工程（原始 tauri.conf.json 的 windows 是空数组）没有静态首窗，
    // 首窗落在需要登录态的路由就会永久停在启动页。
    d += "- **首窗路由照桌面端第一个窗口**：原始 `tauri.conf.json` 的 `app.windows` 是空数组 ⇒ 该工程是\n"
    d += "  **托盘优先**（登录窗/主页窗由前端运行时创建，URL = `/<label>`）；鸿蒙没有托盘，要替它选第一个窗口——\n"
    d += "  落在 `/home` 这类需要登录态的路由会一直停在启动页，照它的登录窗（如 `/login`）设 `url`；\n"
    // 2026-12-10 干净 HuLa 真机（耗时最久的一次，两条都得记）：
    //   ① `app.windows` 是 `[]` ⇒ 鸿蒙侧没有可加载的窗口，`load_url` 一次都没被调用 ⇒ **纯黑**；
    //   ② 有窗口但**没有 `url`** ⇒ 页面加载了却不进任何路由 ⇒ **白页**（截图纯白、零 console 输出）。
    d += "- **窗口三件必须齐：`label` + `url` + 尺寸**。`app.windows` 为空数组 ⇒ 真机**纯黑**\n" +
        "  （`OnPageBegin/OnPageEnd` 全 0，wry 的 `load_url` 一次都不会被调用 —— `R2-PORT-029` 会替你补一条）；\n" +
        "  有窗口但 `url` 缺失 ⇒ **白页**（页面是空路由，`deploy` 甚至可能报 pageLoaded；照参照仓补 `url`，\n" +
        "  首屏要登录态就用 `/login` 这类根路由）。\n" +
        "- **改 `tauri.conf.json` 后必须 `build` 重编 `.so`**：它是**编译期嵌入**的，只跑 `hap` 不生效\n" +
        "  （2026-12-10 实测：改完只 hap ⇒ 包里的配置还是旧的，验证白做一轮）。\n" +
        "- **改 cargo git 依赖（wry/tauri fork）的源码不会触发重编**：cargo 只按 `rev` 记指纹，\n" +
        "  必须删 `target/<triple>/release/.fingerprint/<crate>-*` 才会生效；否则「打点没输出」会被误读成「没执行」。\n"
    // 2026-12-06 HuLa 实测：续跑那轮 `resume` 明明指着 `port`，agent 从没重跑 `port --apply`——
    // 201 次工具全在读源码（sed/read_file），最后只写了一份「迁移现状总结」，八步原地不动。
    d += "- **续跑时第一步就是重跑失败那一步的工具**：`resume` 显示某步 failed ⇒ 立刻\n"
    d += "  `lingqu-cli port --path . --apply`（规则改造）或 `lingqu-cli build --path .`（交叉编译），\n"
    d += "  把它跑出新落档再谈修代码；**不要先读一堆源码**——读 `.rs` 不会让编译通过，只会烧光轮次。\n"
    d += "  （若断点板指着 `port`，`autoport --run` 起跑前已替你跑过一遍：先看 `.lingqu/port.out` 与\n"
    d += "  `.lingqu/agent/cli-run.json` 的 `preStep`，再决定要不要重跑。）\n"
    d += "- **不许用总结代替动手**：本项目只认落档证明，不认「迁移现状总结」。失败那步还没跑出结论，\n"
    d += "  就不要写状态报告式收尾——那是顾问的行为，八步会一直停在原地（2026-12-06 实测）。\n"
    // 0.39.242（2026-12-24 note-gen 实测）：最后几十轮在读 lingqu 自己的源码（main.cj/deploy.cj/verify.cj）
    // 去研究判定怎么算的，DOM storage 与 url 两处一直没修 ⇒ 轮次打满、8/8 done 但真机是错误页。
    d += "- **verify 的 fail/unknown 项 note 里已经写了修法——直接照它改，别去读灵渠源码**" +
        "（`lingqu` 的 `verify.cj`/`deploy.cj`/`main.cj` 等）：读判定实现不会让失败项通过，只会烧光轮次；" +
        "note 说「补 url」就去补 url，note 说「DOM storage」就去补 `.domStorageAccess(true)`。\n"
    d += "- 单条命令要能自己结束：别写会长时间挂住的扫描/交互式命令；"
    d += "估算超过 2 分钟的命令先说明理由再跑。\n\n"

    // 0.39.228（2026-12-13 cc-switch 实测三条）：
    //   ① agent 把 21 个文件整批撤掉，连自己改好的 19 处 ohos 门控一起扔了 ⇒ 错误 25 → 77；
    //   ② 三条 `cannot find function` 全是"定义被 cfg 掉、调用点还在"（只门控了一半）；
    //   ③ 632 次 bash 只编了 4 次（≈158:1），轮次烧在读源码上，落档不动。
    // 三条都是**行为纪律**，写死在任务书里比每条各做一个规则更省轮次（规则只认得出形状）。
    d += "## 回退纪律：只退一步，别整批撤\n"
    d += "- **改动变糟时，只回退刚改的那一步**：`lingqu-cli build` 的落档里有 `baselineErrors`，\n"
    d += "  `errorCount` 比它大 ⇒ 先只看**这一轮**改了哪几个文件，把那几个撤回去再编；\n"
    d += "- **整批撤（`git checkout -- src`、覆盖整棵 `src/`）是禁止动作**：已验证过的修法会一起被扔掉。\n"
    d += "  2026-12-13 cc-switch 实测：21 个文件整批撤 ⇒ 错误从 **25 反弹到 77**，工具当场报「改了反而更糟」；\n"
    d += "- 回退前先记基线：`grep -rl 'not(target_env = \"ohos\")' src-tauri/src | wc -l` 之类能一秒钟数清的\n"
    d += "  判据（门控文件数 / 错误数），撤完立刻用同一个判据复核，确认没把好的改动一起撤掉；\n"
    d += "- 有快照就照快照还原**目标那一版**（先 `ls .lingqu/_snapshot*` 看清每份是哪一代），\n"
    d += "  不要凭印象挑一份覆盖。\n\n"

    d += "## cfg 门控要连调用点（定义与调用点成对）\n"
    d += "- 鸿蒙上 `target_os` **也是 `linux`**、`unix` 也成立，所以 `#[cfg(target_os = \"linux\")]` / `cfg(unix)`\n"
    d += "  门控的桌面代码照样会被编进来；要给它们补 `not(target_env = \"ohos\")`（`R2-PORT-031` 会点名）；\n"
    d += "- **只门控一半是最常见的自我伤害**：把 `fn` / `const` / `mod` / `use` 门控掉、调用点留着，\n"
    d += "  编译就变成 `cannot find function X in this scope` / `cannot find module Y`（E0425/E0433）。\n"
    d += "  2026-12-13 cc-switch 三条正是这样（`get_home_dir` / `CONFIG_LIBRARY_DIR` / `paths_from_dirs`）：\n"
    d += "  改一处门控，就顺手把**同一文件里它的调用点**一起看一遍，成对处理；\n"
    d += "- 桌面专属插件（`tauri_plugin_dialog`、`tauri::tray`、`tauri::menu`）移出鸿蒙依赖段之后，\n"
    d += "  `use`、`.dialog()`、`tray_by_id()`、`maximizable()`、`unminimize()` 这些**调用点**都要门控，\n"
    d += "  鸿蒙侧留同签名降级实现（返回 Err 或固定沙箱路径），保证命令仍注册、不出现 command not found；\n"
    d += "- 判据：改完再编，`E0425/E0433 cannot find …` 必须消失；若反而新增，八成就门控了定义没门控调用点。\n\n"

    d += "## 可写路径：鸿蒙上没有可写的 home\n"
    d += "- **`dirs::home_dir()` / `$HOME` / `/storage/Users/…` 在鸿蒙上不可写**：2026-12-15 cc-switch 实测，"
    d += "`~/.cc-switch` 建目录直接 `Operation not permitted (os error 1)` ⇒ `setup` hook 返回 Err ⇒ "
    d += "tauri 在 setup 失败处 panic ⇒ panic **跨 ArkWeb/ArkTS 的 FFI 边界展开** ⇒ 进程 SIGABRT。"
    d += "真机症状是「装得上、起得来、1 秒后消失」，`deploy` 落档只有 `pageLoaded=false`——"
    d += "**别把它当白页去改 `visible` / `url`**；\n"
    d += "- 修法只有一条：**凡会被写的东西（配置 / 日志 / 数据库 / 缓存）都走应用沙箱**——"
    d += "`/data/storage/el2/base/files`（与 `resolve_app_data_dir` 同口径）。省事做法是在 "
    d += "`get_home_dir()` 里加 `#[cfg(target_env = \"ohos\")]` 分支返回这个目录：`~` 派生出来的一整族路径"
    d += "一次全对上，比逐个改调用点少踩坑；\n"
    d += "- **`dirs::data_dir()` / tauri `app_data_dir()` 在鸿蒙返 `/storage/Users/currentUser/.local/share`**"
    d += "（`$HOME` 派生，目录不可写）：2026-12-25 note-gen 真机实测——前端 plugin-store / plugin-fs 的 AppData 写入失败，"
    d += "ArkWeb 控制台报 `failed to create directory at path: /storage/Users/currentUser/.local/share/<bundle>/article … No such file or directory (os error 2)`"
    d += " 与 `Failed to persist editor layout: Operation not permitted (os error 1)` ⇒ `deploy` 记 `consoleErrorCount>0`、"
    d += "`verify` 判 `launch`/`frontend` fail。修法：在 `run()` 调 `tauri::Builder::default()` **之前**设 "
    d += "`XDG_DATA_HOME`/`XDG_CONFIG_HOME`/`XDG_CACHE_HOME` 到沙箱（`/data/storage/el2/base/files`，可再加 `.config`/`.cache` 子目录；"
    d += "`dirs` crate 认这三个变量）——一次把 `app_data_dir`/`app_config_dir`/`app_cache_dir` 一族全对上；\n"
    d += "- 另（用户 2026-12-25 鸿蒙 PC 实测）：**`/storage/Users/currentUser/appdata/el2/base` 相当于 Windows `%APPDATA%`**，"
    d += "可放应用自身文件、可读可写（文件管理器「系统 > 应用数据 > el2 > base」可见；`hdc shell` 看不到 `/storage/Users`）；"
    d += "XDG 也可指到这里；\n"
    d += "- 反过来，**只读**别的桌面应用配置（`~/.claude`、`~/.codex` 之类）在鸿蒙上没有意义："
    d += "登记为**平台限制**、UI 显示「未扫描」，不要为了它去造一个假 home；\n"
    d += "- 判据：修完 `deploy` 要 `pageLoaded=true`；若进程仍在启动后消失，先取证据——\n"
    d += "  `hdc shell ls /data/app/el2/100/base/<bundle>/files/` 找 `panic.log` / `crash.log`，"
    d += "再 `hdc file recv` 取回（**鸿蒙 hilog 不捕获 Rust stderr**，日志里一行 panic 都看不到）；"
    d += "`/data/log/faultlog/` 对 shell 用户是 Permission denied，别在那儿耗。\n\n"

    d += "## 编译节奏：改一类编一次，只认落档\n"
    d += "- **一次只改一类错误**（同一 error code + 同一成因），改完立刻 `lingqu-cli build --path .`；\n"
    d += "  落档 `exitCode=0` 且 `gates.passed=true` 才算过，`errorCount` 比 `baselineErrors` 涨了就回退这一类；\n"
    d += "- **不要拿读源码代替编译**：2026-12-13 cc-switch 实测一整轮 **632 次 bash 只编了 4 次**（≈158:1），\n"
    d += "  轮次全烧在 `sed -n` / `read_file` / `grep` 上，`build` 落档一动不动；\n"
    d += "- 连续 **8 次**工具调用没有产生新落档 ⇒ 停下来问自己「现在缺的是哪个错误」，然后去编一次；\n"
    d += "- 编译是分钟级的：先用 `bash_start` 起后台任务，再用 `bash_poll` 等，别用 `| tail` 挂住管道\n"
    d += "  （管道右端等 EOF，编译留下的子进程会让它一直等，跟 timeout 设多大无关）。\n\n"

    // 2026-11-20 外部反馈：tauri→鸿蒙移植遇到鸿蒙侧没有的插件/能力时，不要轻易降级——
    // 降级就丢原软件的功能特性。三层适配路径（差异层 → 条件编译 → API 映射）写进任务书，
    // 技能 references（plugins.md）同步；降级是最后手段且必须登记（limit + 人工介入 A3）。
    d += "## 插件不满足：三层适配优先于降级\n"
    d += "- 遇到鸿蒙侧没有对应物的 tauri 插件 / 平台 API，**按顺序走三层适配**，降级是最后手段：\n"
    d += "  ① **wry/tao 差异层**：先查 fork 里有没有 OHOS 分支实现——很多 desktop 方法只是被 "
    d += "`#[cfg(desktop)]` 门控（`center`/`maximizable`/`decorations`…），照 `#[cfg(not(target_env = \"ohos\"))]` "
    d += "拆链即可，**别把\"方法不存在\"当成\"平台没有\"**；能力实在缺就在 fork（github.com/yangyongzhen/tauri / "
    d += "openharmony-ability）建 `fix/<工程>-<问题>` 分支补，patch rev 钉住。\n"
    // 0.39.229（2026-12-13 cc-switch）：agent 在托盘这一族上反复"补 cfg"原地打转十余轮——
    // 因为 E0432 tauri::tray / E0599 tray_by_id 不是"依赖段多写一个 crate"，而是 fork 里整个模块没有。
    d += "  ①b **先分清两种形状，别一律补 cfg**：\n"
    d += "     · `E0432 unresolved import tauri::tray|tauri::menu`、`E0599 no method tray_by_id|unminimize|"
    d += "maximizable|set_decorations` ⇒ **鸿蒙 fork 里整个模块/方法不存在**：只门控 `use` 不动，必须把 "
    d += "`mod` / `impl` / 整段函数与调用点**一起**门控 `#[cfg(not(target_env = \"ohos\"))]`，鸿蒙分支留"
    d += "**同签名 no-op**（返回 `None` / 空实现），并把该能力登记为**平台限制**（不算 bug、不计 A3）；\n"
    d += "     · `tauri_plugin_dialog` 这类**依赖段已移出、模块还在** ⇒ `use` 与调用点**成对**门控 + "
    d += "同签名降级实现（返回 `Err` 或固定沙箱路径），保证命令仍注册；\n"
    d += "     `R2-PORT-032` 的 note 会按特征把两类处置分别列出来，照它做别自己猜。\n"
    // 0.39.231（2026-12-14 cc-switch 实测）：整模块那一类**换模块**两轮编到 0；
    // 逐条补 cfg 跑了 174 轮仍在原地。写法与三个坑照抄即可，别再自己发明。
    d += "  ①c **整模块缺失照这个写法做（两轮就能编到 0，别再逐条补 cfg）**：\n"
    d += "     ```rust\n"
    d += "     #[cfg(not(target_env = \"ohos\"))] mod tray;\n"
    d += "     #[cfg(target_env = \"ohos\")] #[path = \"tray_ohos.rs\"] mod tray;   // 模块名不变 ⇒ 调用点不用改\n"
    d += "     ```\n"
    d += "     同签名 no-op 文件里：**已注册命令必须带 `#[tauri::command]`**（缺了报 `E0433 cannot find "
    d += "__cmd__xxx`）；用 `app.get_webview_window()` 要 `use tauri::Manager;`；**别从 "
    d += "`generate_handler!` 删命令**（删了前端拿到 `command not registered`），保留注册、回 `Err(\"平台限制\")` 即可。\n"
    d += "     setup 里建托盘/菜单的整块、以及 `use tauri::tray::TrayIconBuilder;` 一起门控。\n"
    d += "  ①d **链接期冒出 MSVC 风格参数**（`/MANIFEST:EMBED`、`/MANIFESTINPUT:`、`/DEBUG`、`/LIBPATH`）"
    d += "而目标不是 Windows ⇒ 去 `build.rs` 查 `#[cfg(target_os = \"windows\")]`——它判的是**宿主**，"
    d += "交叉编译时照样为真；改成读 `std::env::var(\"CARGO_CFG_TARGET_OS\") == Ok(\"windows\".into())`。\n";
    d += "  ② **平台条件编译补丁**：依赖层的差异用 `cfg(target_env = \"ohos\")` 依赖段、`[patch.crates-io]`、"
    d += "特性替换解决（同 R2-PORT-005/006/016 的口径——换等价实现，**顺手关掉的默认特性要补回来**）。\n"
    d += "  ③ **API → ArkWeb/鸿蒙系统能力映射**：原生能力（选文件/分享/开应用）用 `ohos_bridge.rs` + ArkTS "
    d += "分发器桥到系统等价物（`DocumentViewPicker` 等），落地要双侧（Rust 调桥 + ArkTS 有同名 cmd 分支）；"
    d += "web 能力找 ArkWeb 等价物（localStorage polyfill、confirm/prompt→应用内对话框）。\n"
    d += "- **降级（登记为 limit）之前必须能说清**：三层为什么都走不通。降级要如实登记（落档 limit + "
    d += "必要时让人拍板），**静默砍功能不算限制，算移植失败**。\n"
    d += "- 判\"平台没有某 API\"前先看它落在 fork 源码的**哪个 impl 块**、有没有被 cfg 门控"
    d += "（§4-174：报错说\"没有\"≠ 真的没实现）。\n"
    d += "- **第三方 crate 先看它的平台实现目录**（§4-189）：`ls <crate>/src/platform/` 或看 feature 表——"
    d += "`clipboard-rs` 只有 win/macos/ios/x11/wayland、**没有 ohos**，而鸿蒙 `target_os` 也是 linux ⇒ "
    d += "编译能过、运行时落进 unix 分支找 X11/Wayland（设备上根本没有）。**\"编译过了\"≠\"这平台有实现\"**；"
    d += "补完一个插件，回头把同族常用插件（剪贴板/通知/托盘/全局快捷键）在扫描名单里逐个点名。\n\n"

    // 0.39.141：dbx 那轮（0.39.138）暴露的缺口——`verify` 的 platform-api 项报了 10 类
    // 「鸿蒙分支是空壳」，而任务书**从没给过这 10 类的具体落法**，agent 只能自己猜，或干脆登记 limit
    // 了事。这不是加新能力，是把已经有结论的东西写进 agent 唯一必读的入口（与 §4-130 同族：
    // 能力已经有、说明书没给 = 它只能瞎摸）。
    d += "## 平台 API 降级落地（`platform-api` 判 fail 时按这张表做）\n"
    d += "逐条改法与代码模板（8 类 API：沙箱根 / `HOME` / `temp_dir` / `Command` / opener / clipboard / dialog / tray）见 "
    d += skillRefPointerFor("platform-api-degrade") + "（先读它再动手）。\n"
    d += "`verify` 报 `platform-api` fail 时，它列的就是**命中了、但鸿蒙分支是空壳**的那几类。"
    d += "**空壳 = `Ok(None)` / `Some(None)` / `return None` / `todo!()` / `unimplemented!()` / "
    d += "返回桌面风格路径**，一律算没落地（判空要认这些包装形态，别只看裸 `None`）。\n"
    d += "| 命中项 | 鸿蒙侧的落法 |\n|---|---|\n"
    d += "| `app_data_dir` / `app_local_data_dir` / `app_config_dir` / `app_cache_dir` | "
    d += "**别信返回值**：鸿蒙上不报错却给桌面路径（`/storage/Users/…`），后续 `create_dir_all` 必 EPERM "
    d += "⇒ `target_env = \"ohos\"` 时定死 `/data/storage/el2/base/files`（配置用其下 `config/`、缓存用 `cache/`）；|\n"
    d += "| `HOME` / `APPDATA` / `dirs::data_dir()` | 同上：别用环境变量拼路径，直接走沙箱根；|\n"
    d += "| `std::env::temp_dir()` | 固定 `files/tmp`（先建目录再写）；|\n"
    d += "| `std::process::Command` | 鸿蒙上**能不用就不用**（多数调用可换成标准库实现）；确需外部命令时必须"
    d += "**绝对路径 + 超时**，失败要回投——PATH 里没有 coreutils 时是 `exit 127`（§4-71）；|\n"
    d += "| `tauri_plugin_opener`（开链接 / 开文件 / 定位文件） | 走 Want 桥：`ohos_bridge.rs` 的 "
    d += "`open_url` / `open_path` + ArkTS 分发器 `startAbility`（`ohos.want.action.viewData`）；"
    d += "**打开应用沙箱目录三方应用做不到**（真机三条路全证伪，§4-187）⇒ 如实提示路径并登记 limit；|\n"
    d += "| `tauri-plugin-clipboard-manager` / `clipboard-rs` | `@ohos.pasteboard`：`getChangeCount()` 能知道"
    d += "\"变了\"，但 `getDataSync()` 在未授权时**返回空而不报错**，声明 `READ_PASTEBOARD` 会装不上"
    d += "（`9568289`）⇒ 自动采集这类**登记 limit**，别写\"已适配\"（§4-190）；|\n"
    d += "- **改完必须复验到判据变**：`" + cliRef + " verify --path .` 之后看 `.lingqu/verify/<工程>.json` 的 "
    d += "`platform-api` 项——要么变 `pass` / `limit`（limit 要逐条说明为什么只能限制），要么仍 fail 且点名到具体 API。"
    d += "**别只改完代码就报\"已落地\"**（写了代码 ≠ 功能可用，§4-191）。\n"
    d += "- 有真机时优先让**实测压过静态推断**：`.lingqu/verify/<工程>.probe.json` 里 `platform:<符号>` 的实测结论"
    d += "优先于扫描结论；没有实测就别把\"静态看着像\"当成通过。\n"
    d += "- 一条都不许\"顺手删掉\"：`platform-api` 是移植项（进 A4 分母），删条目等于改分母（D-020）。\n\n"

    // 0.39.130：cjh 1.6.13 接入华为开发者知识库（MCP http 传输）后，agent 有了权威的
    // 鸿蒙资料源。但"有工具"≠"会用"——不写清何时该查，它会靠模型记忆猜 API 语义
    //（与 §4-130 同族：能力在手、说明书没给）。
    d += "## 鸿蒙知识库（MCP 工具）\n"
    d += "- 你有华为开发者知识库检索工具（`searchDocuments` 搜索鸿蒙 RAG → 拿文档标识，"
    d += "`getDocumentsById` 取文档全文，均来自 `harmonyos_developer_knowledge` 服务器）。\n"
    d += "- **以下场景先查知识库、别靠记忆猜**：① 鸿蒙 API 的准确签名/回调序列/约束（如某 Ability"
    d += " 的生命周期、某 Kit 的权限要求）；② 报错语义与处置（错误码、hilog 关键词）；"
    d += " ③ ArkUI/ArkWeb 组件行为差异；④ 版本相关的行为变化。\n"
    d += "- 用法：`searchDocuments`（query 用中文关键词 + topK）→ 从结果的 `parent` 字段拿文档名 →"
    d += " `getDocumentsById`（最多 10 个）取全文。\n"
    d += "- **结论要带出处**：答 API 语义时注明来自哪篇文档；知识库查不到的再靠记忆，并注明"
    d += " \"知识库未命中，按经验推断\"。\n"
    d += "- **用了就落关联（#36）**：检索结果真的影响了改动（某条 API 限制 → 某处补丁）时，"
    d += "立刻用 `" + cliRef + " refs --action append --path . --body-file .lingqu/ref-in.json` 记一条"
    d += "（字段 `docId` / `docTitle` / `docUrl` / `api` / `files` / `patch` / `quote` / `adopted` / `verifyRef` / `note`；"
    d += "docId 取 searchDocuments 的 `parent`、quote 摘原文；中文走文件 §4-119）。"
    d += "**检索到但没采用**的也记一条并标 `adopted:false`（单独标明，别混进采用）；"
    d += "**不用为此另起一次模型调用**——现场顺手记。复查一条补丁："
    d += "`" + cliRef + " refs --action review --path . --patch <规则号或文件>`（原文摘录 + 设备验证记录）。\n\n"

    d += "## 交叉编译的硬前置（缺了必然失败）\n"
    d += "- 交叉编译依赖工程里的 `src-tauri/.cargo/config.toml` 两段：\n"
    d += "  ① `[target.aarch64-unknown-linux-ohos]` 的 linker / ar / rustflags；\n"
    d += "  ② **`[env]` 段的 `CC_aarch64_unknown_linux_ohos` / `AR_…` / `CFLAGS_…`** —— "
    d += "ring、openssl 这类**含 C 代码**的依赖靠它找到 NDK clang。\n"
    d += "- 缺 ② 的症状：`cc-rs: command did not execute successfully: \"cc\" … "
    d += "--target=aarch64-unknown-linux-ohos`（0.39.7 实测：`ring` 的 curve25519.c 编译失败，build 落档 exitCode=101）。\n"
    d += "- 看到这条错**先查 `.cargo/config.toml` 的 `[env]` 段**，不要改 Rust 源码；"
    d += "`t2h:port` 的 R2-PORT-008 在缺段时会给出要追加的片段。\n"
    d += "- 回滚改造时别只回滚 `Cargo.toml`：`.cargo/config.toml` 与 `rust-toolchain.toml` 是交叉编译的地基，"
    d += "把它们回滚掉等于把 build 打回失败态。\n"
    // 0.39.177（HuLa 真机一键迁移实测，白烧多轮）：agent 直接 `build`，而工程里**没有 `.lingqu/port/` 落档**
    // —— 规则一条都没跑过（Cargo.toml 的 patch、`.cargo/config.toml` 的 [env]、沙箱路径全没改），
    // 于是编译一路撞错、它再逐个手改，轮次就这么烧掉了。
    d += "- **先 `port --apply` 再 `build`**：`.lingqu/port/<工程>.json` 不存在 ＝ 改造规则一条都没跑过。\n"
    d += "  先跑 `" + inp.cliPath + " port --path . --apply`，看它报了几条 applied / 几条 guide，再编译；\n"
    d += "  跳过这一步等于把「该由规则机械完成的事」改成自己手改，既慢又容易漏。\n"
    d += "- 编译报 `error[E0433]: cannot find module or crate `tauri_plugin_xxx``：上游把**移动端专属插件**挂在\n"
    d += "  `#[cfg(mobile)]` 下，而鸿蒙上 tauri 的 `mobile` **也是真**，但这些 crate 只声明在 android/ios 依赖段。\n"
    d += "  处置：把那个 cfg 收窄成 `#[cfg(all(mobile, not(target_env = \"ohos\")))]` 再重跑 build（见指纹 FP-025）；\n"
    d += "  **别**去 Cargo.toml 给 ohos 段加 android/ios 专用 crate——它们本身不为 ohos 编译。\n\n"

    // 0.39.99（note-gen-2 实测，2026-11-08）：技能 references 里**早就写了**「reqwest 要
    // default-features = false + rustls-tls」，agent 照样踩——因为日志症状串（OpenSSL /
    // pkg-config）与"reqwest 的默认特性"之间没有字面联系，而上面「硬前置」那节又把它
    // 引向"配 CC / pkg-config"。所以这条必须进任务书（agent 唯一必读的入口），
    // 规则 R2-PORT-016 是兜底（重跑 port 就改好了）。
    d += "## TLS 栈（reqwest 拉 openssl-sys 在 OHOS 上是必死项）\n"
    d += "- 症状（两串常同时出现）：`Could not find directory of OpenSSL installation`、"
    d += "`pkg-config has not been configured to support cross-compilation`；"
    d += "紧随其后的 custom build command 是 `openssl-sys`。\n"
    d += "- 根因：`reqwest` 的**默认特性**含 `default-tls`（→ native-tls → openssl-sys）。"
    d += "工程里写了 `features = [… \"rustls-tls\" …]` **不等于**关掉了它，两个后端会同时进依赖树。\n"
    d += "- 处置：`t2h:port` 的 **R2-PORT-016** 已经自动改——加 `default-features = false`、"
    d += "补 `rustls-tls`，并把 `charset` / `http2` / `system-proxy` 这些**纯 Rust 的默认项补回来**"
    d += "（否则是顺手砍特性、改行为）。**先重跑 `port --path . --apply`**，不要手改；"
    d += "它转 guide 说明是 git/path 依赖或 reqwest < 0.11，那时按 `after` 里的模板改。\n"
    d += "- 自查（改完这条应为空）：`cargo tree --target aarch64-unknown-linux-ohos -i openssl-sys`。\n"
    d += "- **死路，别走**：去装 OpenSSL、给 pkg-config 配 `PKG_CONFIG_ALLOW_CROSS`、"
    d += "把 `OPENSSL_DIR` 指到宿主的 OpenSSL——目标平台根本没有它，只会白烧轮次。"
    d += "同理依赖树里出现 `native-tls` / `openssl` crate，都该换成 `rustls`。\n\n"

    // 0.39.164（HuLa 实测，2026-12-01）：同一个 `pkg-config has not been configured …` marker，
    // 这次真因是 `rfd ← tauri-plugin-dialog`（tauri/tao/wry 早就 patch 到 fork 了）。
    // 规则与技能里只写"patch wry/tao"，agent 照着做只是重复劳动 ⇒ 必须进任务书，并给反查命令。
    d += "## GTK/glib 依赖链（pkg-config 报错的两种成因）\n"
    d += "- 症状：`error: failed to run custom build command for glib-sys` / `gobject-sys` / `gtk-sys`…，"
    d += "并带 `pkg-config has not been configured to support cross-compilation`。\n"
    d += "- 这条链是**症状不是根因**，先用一条命令反查谁把它拉进来："
    d += "`cargo tree --target aarch64-unknown-linux-ohos -i glib-sys`。\n"
    d += "  · 上游是 `wry` / `tao` ⇒ fork patch 没落（`R2-PORT-006`，重跑 `port --path . --apply`）。\n"
    d += "  · 上游是 `rfd` / `tauri-plugin-dialog` / 别的带 GTK 后端的插件 ⇒ **patch tauri 一点用都没有**："
    d += "把那个插件从 `[dependencies]` 移到 `[target.'cfg(not(target_env = \"ohos\"))'.dependencies]`，"
    d += "Rust 侧 `.plugin(...)` 用同一 cfg 门控（`R2-DEPS-016` 给模板，HuLa 2026-12-01 实测有效）。\n"
    d += "- 判据（改完这条命令必须没输出）：`cargo tree --target aarch64-unknown-linux-ohos -i glib-sys`。\n"
    d += "- **死路，别走**：给 pkg-config 配 `PKG_CONFIG_ALLOW_CROSS` / `PKG_CONFIG_SYSROOT_DIR`，"
    d += "或去装宿主 GTK 开发包——目标平台根本没有这些库。\n"
    d += "- 代价要说清：排除插件后鸿蒙侧就没有该能力（如文件对话框），要么接 ArkTS 桥"
    d += "（`DocumentViewPicker`，形态见技能 `native-ui-bridge.md`），要么登记平台限制，**别假装能用**。\n"
    d += "- **为什么会连着撞好几族**：鸿蒙的 `target_os` 是 `linux`、`target_env` 是 `ohos`，所以 "
    d += "`#[cfg(desktop)]`（= `not(android/ios)`）、`[target.\"cfg(not(any(target_os = \\\"android\\\", "
    d += "target_os = \\\"ios\\\")))\".dependencies]`、`cfg(target_os = \"linux\")` **三种常见写法全都命中鸿蒙** ——"
    d += "GTK（对话框）、ALSA（录音/放音）、Wayland（截屏）、autostart/updater 会被一起拉进来。"
    d += "**一次性按族排除**（目标段 + `#[cfg(all(desktop, not(target_env = \"ohos\")))]`），"
    d += "别一个 crate 一个 crate 地修（那样每轮只前进一关）。\n"
    d += "- **其中机械部分规则已经会做，先跑 `lingqu-cli port --path . --apply` 再手改**："
    d += "`R2-PORT-020` 收窄 `not(any(android,ios))` 与 `cfg(target_os=\"linux\")` / `cfg(unix)` 段头；"
    d += "`R2-PORT-025` 把 dialog 移出鸿蒙并**同步门控 `capabilities` 里它的权限**"
    d += "（不同步会报 `Permission dialog:default not found`）；"
    d += "`R2-PORT-026` 门控注册点，并把桌面 crate 的 `not(any(android,ios))` 与 `any(android,ios)` **成对**加宽到 ohos。"
    d += "规则报「需人工」的才动手（例：只有桌面分支没有移动分支、或工程没有桌面专属 capability）。\n\n"

    // 0.39.165（用户当场质问，2026-12-01）：闸门报「.so 里没有内嵌前端资源」，而
    // 「pnpm build → touch tauri.conf.json → 重编」这条顺序**只写在 AGENTS §4-195**（我们自己的
    // 开发坑清单，agent 不读），任务书与技能都没有 ⇒ cjh 拿不到、也不会自己想到（§4-130 同族）。
    d += "## 前端资源必须编进 `.so`（只重打 HAP = 真机跑旧界面）\n"
    d += "- 现象：编译产物出来了，闸却报「前端指纹闸：`.so` 里没有内嵌前端资源」或「N 个新产物没进 `.so`」。\n"
    d += "- 原因：ArkWeb 下前端由 **tauri 的 build script 编进 `.so`**，而那个 script **只在 `tauri.conf.json`"
    d += "或前端产物变化时重跑**；只改 `lib.rs`、只重新 `cargo build` 都不会重嵌。\n"
    d += "- 处置（顺序写死，少一步都不生效）：① 先跑工程自带的前端构建（`pnpm build` / `npm run build`，"
    d += "产物要落进 `tauri.conf.json` 的 `frontendDist`，常见是 `dist/`）；② `touch src-tauri/tauri.conf.json`；"
    d += "③ 重跑 `lingqu-cli build --path .`（或 `t2h:build`）。\n"
    d += "- 判据：`build` 落档的 `assetDiff` 里 `matched` 不为 0，且 `missingInSo` / `staleInSo` 都为空。\n"
    d += "- **别走的路**：把 `dist/` 手工塞进 `rawfile/`（那是死资源，真机读不到）、或只重打 HAP 不重编 `.so`。\n\n"

    // 0.39.235（2026-12-15 cc-switch 真机）：前端资源确实进了 `.so`、pageLoaded 也 true，
    // 真机却是应用自己的错误边界页——ArkWeb 默认不开 DOM storage，localStorage 是 null。
    // 这条只在"页面起来了但业务 JS 崩"时才出现，agent 不知道就会去改前端代码。
    d += "## 前端起来了但界面报错（ArkWeb 开关缺位）\n"
    d += "- 现象：`deploy` 报 `pageLoaded=true`、`pidof` 有值，真机却是**应用自己的错误页**"
    d += "（React 错误边界「界面遇到了问题」/ 空白）；hilog 里 `ARKWEB-CONSOLE` 有 "
    d += "`TypeError: Cannot read properties of null (reading 'getItem')`；\n"
    d += "- 根因：**ArkWeb 默认不开 DOM storage**，`window.localStorage` 是 **`null`**（不是空对象）⇒ "
    d += "前端第一处 `localStorage.getItem(...)` 立刻 TypeError ⇒ 渲染成错误页。"
    d += "`pageLoaded=true` 只代表「页面加载完成」，**不代表界面可用**（§4-63 假绿的另一副面孔）；\n"
    d += "- 处置：Web 组件必须显式开 `.domStorageAccess(true)`。它不在你的 Rust 代码里，而在 ohpm 包 "
    d += "`@ohos-rs/ability` 的 `src/main/ets/webview/DefaultWebview.ets`（`Web({...}).javaScriptAccess(...)` "
    d += "那串属性链）：\n"
    d += "  · 临时验证：给 `gen/ohos/oh_modules/.ohpm/@ohos-rs+ability@<ver>/…/DefaultWebview.ets` 的 "
    d += "`Web(...)` 链补一行 `.domStorageAccess(true)`，再 `hap` + `deploy`（hvigor 会重编 ArkTS）；\n"
    d += "  · 要可复现：把该包 vendored 成本地 `file:` 依赖（或换带该属性的版本）——`ohpm install` 会把手改覆盖掉；\n"
    d += "- **怎么知道是这一类（0.39.242）**：`verify` 的 `launch`/`frontend` 是 `unknown`"
    d += "（note 写「渲染**未证实**」/`windowUrlGap` 非空）时，**先查 ArkWeb 控制台报错**："
    d += "`\"<hdc 绝对路径>\" shell hilog -x | grep ARKWEB-CONSOLE | grep -E 'TypeError|ReferenceError|Uncaught|Cannot read propert'`"
    d += "（hdc 路径见「工具箱」的环境前置）。有 `getItem`/`localStorage` 的 TypeError ⇒ **就是本节（DOM storage）**，"
    d += "不是 url 问题；一条 JS 报错都没有，才去按「补 url / 白页」查；\n"
    d += "- 判据：hilog 的 `ARKWEB-CONSOLE` 不再有 `getItem` 报错，且**截图**是正常业务界面。\n"
    d += "- **别被 `pageLoaded=false` 骗**：两种假阴性都实测过——① deploy 只抓 40 行 hilog，"
    d += "页面稍慢一点 `OnPageEnd` 还没出来就判 false；② 0.39.245 note-gen 真机：新 HAP **正常渲染**后，"
    d += "ArkWeb `scheme_handler` 的 DEBUG 日志 1 秒内冲爆默认 512KB 的 app 缓冲，把最早的 "
    d += "`OnPageEnd httpStatusCode:200` 整组 `nweb_handler_delegate` 行挤掉——事后 "
    d += "`hilog -x | grep OnPageEnd` 恒为 0（连 `hilog -Q pidoff/domainoff` 都救不了），"
    d += "看着像没加载，实际截图界面正常。\n"
    d += "  · **自采证据（deploy 0.39.245 已内置；手动核验照做）**：`aa start` **之前**挂设备端过滤流落文件，"
    d += "写出的瞬间即落盘、不受缓冲淘汰影响：\n"
    d += "    `\"<hdc 绝对路径>\" -t <serial> shell \"sh -c 'hilog -r; rm -f /data/local/tmp/lingqu_page_evidence.log; "
    d += "timeout 30 hilog -e OnPageEnd > /data/local/tmp/lingqu_page_evidence.log 2>&1 &'\"`\n"
    d += "    再 `aa start`，启动后 `\"<hdc 绝对路径>\" -t <serial> shell \"cat /data/local/tmp/lingqu_page_evidence.log\"`："
    d += "有 `OnPageEnd httpStatusCode:200` 即页面加载完成；空文件才去找加载失败原因。\n"
    d += "  · 证据要**计入诊断文件** `.lingqu/deploy/<工程>.log` 的 `[page-evidence]` 小节（deploy 已自动写），"
    d += "别只贴聊天里，会话压缩就没了。\n"
    d += "- 先 `hdc shell pidof <bundle>` + 截图；进程活着、界面正常就按上面自采证据并复跑一次 deploy 拿读数，别急着重编。\n\n"

    // 0.39.100（note-gen-2 实测，2026-11-09）：⑤ build 过了接 ⑥ hap，工具如实报
    // 「找不到鸿蒙工程脚手架 <src-tauri>/gen/ohos/build-profile.json5 —— 先用 cargo tauri ohos init --ci 生成」，
    // 可任务书与技能 references 里**一次都没提 init**（技能只有 `cargo tauri ohos build`）⇒ agent 到这一步
    // 只会撞墙，或去全盘搜 ohos 目录（2026-11-07 那次为找 gen/ohos 全盘扫描、挂死 565s）。
    // 与 §4-130 同一个补法：能力/命令必须进任务书，并写清「哪一步之前必须有它」。
    d += "## 装配 HAP 前：鸿蒙脚手架必须先生成\n"
    d += "- 判据只有一处：`<工程>/src-tauri/gen/ohos/build-profile.json5` 存在"
    d += "（扁平布局工程就是 `<工程>/gen/ohos/build-profile.json5`）。没有它，`hap` 会在前置检查里"
    d += "**1 秒内**如实报「找不到鸿蒙工程脚手架」，根本不会进 hvigor —— 看到这句就补脚手架，别去查签名或 SDK。\n"
    d += "- 生成：在 `src-tauri` 目录下跑 `cargo tauri ohos init --ci`（需要 tauri-cli 的 OHOS 分支）；"
    d += "工程本来就有 `ohos` 分支或已提交的 `gen/ohos` 时，从那里取回，别重新 init。\n"
    d += "- **别删掉整个 `gen/ohos` 再 init**：签名材料与 `bundleName` 都挂在 `build-profile.json5` 上，"
    d += "重生成等于把它们清掉，`hap` 会改报签名类错误（下一节）。要么在它上面改，要么先备份。\n"
    // 0.39.100（note-gen-2 实测）：脚手架是**后生成**的，而 `port --apply` 跑在它还不存在的时候
    // ⇒ R2-PORT-015 无文件可改 ⇒ 新 hvigorfile.ts 带着 tauri 钩子，hap 直接死在 00308018。
    // 生成类命令会把你做过的改造覆盖回去，**顺序必须写死**。
    d += "- **脚手架就位后必须重跑一次改造**：`port --path . --apply`（幂等，带标记即跳过）。"
    d += "它在注掉 `gen/ohos/entry/hvigorfile.ts` 里的 tauri Rust 钩子（规则 R2-PORT-015）——"
    d += "那条钩子跑 `cargo tauri ohos dev-eco-studio-script`，要读 dev server 的 addr 文件，"
    d += "非 dev 场景必 panic ⇒ hvigor `00308018 Unknown Error`。\n"
    d += "  判据：看 `hvigorfile.ts` 里 `afterRun(buildRustCode)` 那行**还在不在**、同目录有没有 `.bak`"
    d += "与 `lingqu: R2-PORT-015` 标记；**「规则存在」不等于「已经注过」**。\n"
    d += "- 「有脚手架」≠「能装配」：通过只看 `hap` 落档的 `built` 与 `gates.failures`；"
    d += "`built=true` 之后还要点名 `libs/arm64-v8a/lib<模块名>.so` 在不在。\n\n"

    // 2026-11-07 实测：任务书**只写了 `sign --path .`**，没写 CLI 早就有的 `--login` / `--auto`，
    // agent 于是在签名这一步自己开浏览器登录 AGC 网页——拿不到本机回调的 tempToken、也不注册设备，
    // 白花一次人工介入，签名照样没过。凡"工具明明有能力、任务书没写"的缺口，都按这个补法：
    // **把两条路和判据写死**，并明确哪一步只能人做、人做之前要先说清什么。
    d += "## 签名与登录（真机装不上，绝大多数卡在这一步）\n"
    d += "华为设备**只信任华为签发、且 profile 的 device-ids 含本机 UDID 的证书**。"
    d += "所以「有 signed.hap」≠「能装」，判据是这三样对不对得上：`mode` / 材料 / profile 里的 UDID。\n"
    d += "顺序固定，别跳步：\n"
    d += "1. `sign --path .` —— 体检：读 `mode`（debug/release）、材料是否齐全、profile 里有没有本机 UDID；\n"
    d += "2. **`sign --auto --path .`** —— 自动签发：注册设备 → 申请调试证书 → 申请 profile → " +
        "按 DevEco 命名落盘 → 写回 `build-profile.json5`（原文件先备份）。\n" +
        "   **令牌失效时它会自己起登录**，并把授权链接交回来（结果里 `needLogin` / `loginUrl`，界面也会给按钮）；\n" +
        "   人在浏览器授权完成后，**直接重跑同一条 `sign --auto`** 就行——不需要你再单独跑 `--login`；\n"
    d += "3. 再重跑 `hap --path .` → `deploy --path .`。\n"
    d += "**签名只走 `sign --auto` 这一条路**（0.39.179 用户实测：agent 在签名上反复绕圈烧轮次）：\n" +
        "不许去 DevEco 手工点签名、**不要自己 `start` / `rundll32` / `open`** 开 AGC 网页登录、不许换别的签名方案——" +
        "那样拿不到本机回调的 tempToken，也不会把设备注册进 profile，等于白花一次人工介入。\n"
    d += "**第 2 步里的人那一环你替不了，也不许假扮**（AGC 授权**必须人在浏览器里授权一次**）：" +
        "需要授权时，用 `lingqu-decision` 块一次性说清三件事：" +
        "**为什么必须登录 / 点哪里（界面「华为账号登录」按钮，或结果里的 `loginUrl`）/ 本机 UDID 是多少**；" +
        "说完停下等人，别绕圈。\n"
    d += "报错对照（先对号，别乱改代码）：\n"
    d += "- `9568320 no signature file` → 压根没签上，走上面第 2、3 步；\n"
    d += "- `9568322 signature verification failed due to not trusted app source` → 三种，先分清是哪种：" +
        "① **release profile 不含 device-ids（正常，别修）**；" +
        "② debug 材料里没有本机 UDID（用 `--auto` 注册设备）；" +
        "③ **签 HAP 用的证书 ≠ profile 里绑的证书**（复用云端同名证书时本地 `.cer` 还是更早那张，" +
        "`sign --auto` 现在会自检并重下；重下后仍报就说明 `.p12` 与证书不是一把钥匙 → " +
        "`sign --auto --newKeys` 换一套材料）；" +
        "**注意「设备上装着同包名的另一套签名」报的是 `9568332`（见下一条），别混**；\n"
    d += "- `00303074 … bundleName … does not match` → 包名与 profile 不一致：**新包名只能去 DevEco 自动签名一次**" +
        "（计一次人工介入）；**不许改 `bundleName` 去蹭别人签发的 profile**；\n"
    d += "- `00303242` / `GCM tag mismatch` → `.p12` 口令解不开（材料多半是拷来的），用 `sign --newKeys` 重生成材料；\n"
    d += "- `9568332 install sign info inconsistent` → 同包名装过另一套签名，先 `bm uninstall -n <包名>` 再装。\n"
    d += "**底线**：不许伪造签名、不许改包名套别人的 profile——宁可如实报「签名未完成、等人登录」，" +
        "也不要交一个装不上的 HAP 说成迁完了。\n\n"

    d += "## 预算与收尾\n"
    d += "- 最多 ${budget} 轮工具调用、约 ${minutes} 分钟；到上限就收尾，别硬撑；\n"
    d += "- **每完成一步用一行报进度**：`[步骤] 通过/未过 ｜ 一句话`；\n"
    d += "- 收尾分三段、每段不超过 3 行：**做了什么 / 没做什么 / 需要你做什么**；\n"
    d += "- 需要人拍板的（要不要 patch 某依赖、签名走 debug 还是 release、要不要装某 SDK）："
    d += "用 `lingqu-decision` 代码块写，块里一行 JSON `{\"rule\":\"…\",\"decision\":\"accepted|ignored\",\"why\":\"…\"}`，"
    d += "界面会渲染成确认卡；\n"
    d += "- 现在开始：先跑 `resume`，然后按上面的循环干活，不要等我确认。\n"
    return d
}

/**
 * 停滞判定（纯函数）：最近 [window] 次快照是否**完全一样**。
 *
 * 为什么要它：agent 绕圈是真实风险（同一个错改两遍又改回去）。落档不动 = 它没在推进，
 * 这时候叫停、让它总结、把主动权交回人，比继续烧 token 好。
 * 空历史/样本不足 → false（**不许**把"刚开始"误判成卡住）。
 */
public func isStalled(history: ArrayList<String>, window: Int64): Bool {
    if (window <= 1) {
        return false
    }
    if (Int64(history.size) < window) {
        return false
    }
    let first = history[0]
    // #14 核实结论：空快照 = 没读到落档（可观测数据缺失），不是"它一直没动"。
    // 按 §4-63「没测到 ≠ 没通过」，读盘失败时宁可不报停滞，也不误杀正在干活的 agent；
    // 既有单测 testStallDetectionNeedsEnoughIdenticalSamples 已钉住此口径，保留。
    if (first.size == 0) {
        return false
    }
    for (h in history) {
        if (h != first) {
            return false
        }
    }
    return true
}

/** 快照签名：把 8 步的 (步骤, 在不在, 过没过, 摘要) 压成一行，用于停滞比较 */
public func autoportSnapshot(rows: ArrayList<MigrateRow>): String {
    return autoportSnapshotWith(rows, -1)
}

/**
 * 快照签名 + **agent 活动量**（0.39.8）
 *
 * 为什么必须带上 agent 活动：0.39.7 端到端实测，agent 正在跑分钟级交叉编译时落档当然不动，
 * 连续 6 次轮询就被判「AI 好像在绕圈」——它其实在干活（那轮 trace 有 24 次工具调用）。
 * 假停滞会诱导人去按中止，等于把正在干活的代理打断。
 *
 * @param traceLines 会话跟踪文件（`<工程>/.lingqu/agent/trace.jsonl`）的行数；
 *                   传负数表示"取不到"，此时退化成只看落档（老行为）。
 */
public func autoportSnapshotWith(rows: ArrayList<MigrateRow>, traceLines: Int64): String {
    var s = ""
    for (r in rows) {
        var state = "none"
        if (r.skipped.size > 0) {
            state = "skip"
        } else if (r.ran && r.ok) {
            state = "ok"
        } else if (r.ran) {
            state = "bad"
        }
        if (s.size > 0) {
            s += "|"
        }
        s += "${r.step}:${state}:${r.note}"
    }
    if (traceLines >= 0) {
        s += "|agent:${traceLines}"
    }
    return s
}

/** 有多少步已经有结论（ran 且 ok） */
public func autoportDoneCount(rows: ArrayList<MigrateRow>): Int64 {
    var n: Int64 = 0
    for (r in rows) {
        if (r.ran && r.ok) {
            n += 1
        }
    }
    return n
}

/**
 * 有多少步**已经有定论**：通过（ran && ok）**或**明确跳过（如"未连接真机"）。
 *
 * 与 `autoportDoneCount` 的区别：跳过的步不算"通过"，但它确实"有结论、不用再等"。
 * 停滞判定要用这一条——见 `autoportAllConcluded`。
 */
public func autoportConcludedCount(rows: ArrayList<MigrateRow>): Int64 {
    var n: Int64 = 0
    for (r in rows) {
        if ((r.ran && r.ok) || r.skipped.size > 0) {
            n += 1
        }
    }
    return n
}

/**
 * R-1 的监管态提醒（0.39.129）：连撞 ≥2 步而 `.lingqu/notes/` 还是空的 → 提醒一句。
 *
 * 为什么需要它：0.39.120 首轮取证——EcoPaste 连撞 4 次坑，notes / diagnose / pr 三个目录全空，
 * 界面只写"步骤失败"，看不出"机制在位但 agent 没在用"。任务书纪律（0.39.126）是"要求"侧，
 * 这是"观测"侧：撞了坑没落经验，界面上必须说出来。
 *
 * 判据：失败步 = `ran && !ok && skipped == ""`（跳过是环境事实，如没插设备，不算撞坑）；
 * `notesPresent=true`（agent 在用飞轮）→ 不提醒。纯函数，便于单测。
 */
public func flywheelHintOf(rows: ArrayList<MigrateRow>, notesPresent: Bool): String {
    if (notesPresent) {
        return ""
    }
    var failed: Int64 = 0
    for (r in rows) {
        if (r.ran && !r.ok && r.skipped == "") {
            failed += 1
        }
    }
    if (failed < 2) {
        return ""
    }
    return "已 ${failed} 步失败而 `.lingqu/notes/` 还是空的——按任务书纪律，让 agent 先落经验（`lingqu-cli notes append` / `diagnose`）再重试（R-1：机制在位 ≠ 会用）"
}

/**
 * R-1「必转」闸（0.39.220）：**撞了坑却没落经验，这一轮就不算收口**。
 *
 * 为什么加它（2026-12-10 干净 HuLa 实测）：228 行 agent trace 里 `notes append` / `diagnose` / `pr`
 * 的真实调用 **0 次**，而同一轮它撞了四类坑（坏 target 产物假编译错 / 前端指纹闸 / AGC token / UDID）；
 * 界面却把这一轮报成「已收尾／全部通过」。任务书第 120–127 行早写了三件事与判据，
 * `notes`/`diagnose`/`pr` 三个子系统也都注册了——**纪律被忽略，说明"建议"不够**。
 *
 * 与 `flywheelHintOf` 的区别：那个是"≥2 步失败才提示一句"（观测侧，可晚可漏），
 * 这个是一步失败就**改结论**（判据侧）：失败 ≥1 且 notes 仍为空 ⇒ 在收口结论后追加"未收口"，
 * 让"完成"这两个字不再盖住"经验没落"。
 *
 * 纯函数：notesPresent=true（agent 在写经验）⇒ 不说话；没有失败步 ⇒ 不说话（空跑不算）。
 */
public func flywheelClosureGateOf(rows: ArrayList<MigrateRow>, notesPresent: Bool, verifyFail: Int64): String {
    if (notesPresent) {
        return ""
    }
    var failed: Int64 = 0
    for (r in rows) {
        if (r.ran && !r.ok && r.skipped.size == 0) {
            failed += 1
        }
    }
    if (failed == 0 && verifyFail <= 0) {
        return ""
    }
    var why = ""
    if (failed > 0) {
        why = "${failed} 步失败"
    }
    if (verifyFail > 0) {
        if (why.size > 0) {
            why += "、"
        }
        why += "移植验收 ${verifyFail} 项失败"
    }
    return "；⚠ 未收口：${why}而 `.lingqu/notes/` 是空的——按纪律先落经验（`lingqu-cli notes append --path . --rule <规则号或指纹号> --body-file <UTF-8 文件>`）再报完成（R-1）"
}

/**
 * 全部步骤都有结论了吗（0.39.41）。
 *
 * 为什么停滞判定必须让它一票否决：**活干完了，落档本来就不会再变**。
 * 0.39.34 只处理了"还在干活"（agent 活动量、WS 帧数），却没处理"已经干完"——
 * 于是用户看到的现象是：迁移全绿、报告都生成了，界面还在喊
 * 「AI 连续 20 次轮询落档没有变化，建议点「停止」后让它总结，或直接接管」。
 * 判据：8 步全部"通过或跳过" ⇒ 没有"该变而没变"的东西 ⇒ 不判停滞。
 */
public func autoportAllConcluded(rows: ArrayList<MigrateRow>): Bool {
    if (rows.size == 0) {
        return false
    }
    return autoportConcludedCount(rows) >= Int64(rows.size)
}

/**
 * 移植验收口径的一句话（B1，0.39.241）：把 verify 落档的通过率与 fail/unknown 并进结论。
 *
 * 为什么不能只报「8 步均有结论」：断点板 100% 只说明**每一步都有结论**，不说明**移植成功**
 * （2026-12-24 note-gen 实测：8/8 done 却 3/7 通过、1 失败 3 未测，真机是应用自己的错误页）。
 * 纯函数：total<=0（没跑过 verify）⇒ 空串，不编数字。
 */
public func verifyBriefOf(pass: Int64, fail: Int64, unknown: Int64, total: Int64): String {
    if (total <= 0) {
        return ""
    }
    var detail = ""
    if (fail > 0) {
        detail += "失败 ${fail}"
    }
    if (unknown > 0) {
        if (detail.size > 0) {
            detail += "、"
        }
        detail += "未测 ${unknown}"
    }
    var s = "移植验收 ${pass}/${total} 通过"
    if (detail.size > 0) {
        s += "（${detail}）"
    }
    return s
}

/** 移植验收是不是**全部通过**（纯函数）：没跑过（total<=0）或有 fail/unknown 都不算 */
public func verifyAllPassedOf(pass: Int64, fail: Int64, unknown: Int64, total: Int64): Bool {
    return total > 0 && fail == 0 && unknown == 0 && pass > 0
}

/**
 * 一句话结论（AI 自动迁移版）。
 *
 * 与确定性流程的区别：这里的"通过"只认落档，而且**跳过也算进了进度**（没插设备是环境事实）。
 * B1（0.39.241）：`全部通过` 只在**移植验收也全过**时才用；有 fail/未测就写「N 步均有结论；移植验收 …」。
 */
public func autoportVerdict(rows: ArrayList<MigrateRow>, finished: Bool, stalled: Bool): String {
    return autoportVerdictWithVerify(rows, finished, stalled, 0, 0, 0, 0)
}

/** 带 verify 统计的结论（B1）：main.cj 读 verify 落档后走这里 */
public func autoportVerdictWithVerify(rows: ArrayList<MigrateRow>, finished: Bool, stalled: Bool,
    vPass: Int64, vFail: Int64, vUnknown: Int64, vTotal: Int64): String {
    if (rows.size == 0) {
        return "还没开始"
    }
    if (stalled) {
        return "AI 好像在绕圈（落档连续没变化）——建议停下看它卡在哪"
    }
    var failed = ""
    var skipped = 0
    for (r in rows) {
        if (r.ran && !r.ok && r.skipped.size == 0 && failed.size == 0) {
            failed = r.title
        }
        if (r.skipped.size > 0) {
            skipped += 1
        }
    }
    let done = autoportDoneCount(rows)
    if (failed.size > 0) {
        if (finished) {
            return "停在「${failed}」（已通过 ${done} 步）"
        }
        return "进行中：正在处理「${failed}」"
    }
    if (skipped > 0) {
        return "代码链 ${done} 步通过；真机步骤跳过 ${skipped} 步"
    }
    let brief = verifyBriefOf(vPass, vFail, vUnknown, vTotal)
    if (brief.size == 0) {
        return "${done} 步均有结论（移植验收未跑）"
    }
    if (verifyAllPassedOf(vPass, vFail, vUnknown, vTotal)) {
        return "全部通过（${done} 步）；${brief}"
    }
    return "${done} 步均有结论；${brief}"
}

/** 升级给人的一句话（预算/停滞/失败都走它，界面直接显示在结果卡顶部） */
public func escalationLine(stalled: Bool, overBudget: Bool, minutes: Int64): String {
    return escalationLineFor(stalled, overBudget, minutes, false)
}

/**
 * 同上，但把「已经全部有结论」也纳入判据（0.39.41）。
 *
 * `finished=true` 时一律不叫人：活干完了，落档不再变化是**正常**，不是绕圈。
 * 这正是用户实测的那条误报——迁移全绿了，界面还在喊"建议点停止后让它总结"。
 */
public func escalationLineFor(stalled: Bool, overBudget: Bool, minutes: Int64, finished: Bool): String {
    if (finished) {
        return ""
    }
    if (stalled) {
        return "AI 连续 ${AUTOPORT_STALL_POLLS} 次轮询落档没有变化，建议点「停止」后让它总结，或直接接管。"
    }
    if (overBudget) {
        return "已超过时间预算（${minutes} 分钟）：点「停止」让它收尾，别硬等。"
    }
    return ""
}

/**
 * 「已交接」判定（纯函数，0.39.88）。
 *
 * 为什么需要：`isStalled` 只认"落档连续不变"，而 0.39.87 实测的现场是**没人推、也没人知道**——
 * agent 自己 `turn_done`（rounds=33 / tools=32）之后交了报告就收工，监管态却仍显示
 * 「进行中：正在处理「交叉编译」」，`stalled=false / finished=false`，用户盯着屏幕以为它在干活。
 * 这不是绕圈（它没在动），也不是完工（活没干完），是**第三态：已交接**。
 *
 * 三条同时成立才算，任何一条不成立都不许报（宁可晚报，不可谎报）：
 *   turnEnded     轨迹最后一条是 `turn_done` —— 这一轮真的收了
 *   !allConcluded 8 步还有没结论的 —— 活确实没干完
 *   !busy         没有工具在跑 —— 不是"正在干活"
 */
public func handoffDue(turnEnded: Bool, allConcluded: Bool, busy: Bool): Bool {
    return turnEnded && !allConcluded && !busy
}

/** 交接时的一句话结论（纯函数）：说清「谁停了 / 到哪一步 / 该谁接手」 */
public func autoportHandoffVerdict(rows: ArrayList<MigrateRow>): String {
    let done = autoportConcludedCount(rows)
    let total = Int64(rows.size)
    var failed = ""
    for (r in rows) {
        if (r.ran && !r.ok && r.skipped.size == 0 && failed.size == 0) {
            failed = r.title
        }
    }
    var at = ""
    if (failed.size > 0) {
        at = "，卡在「${failed}」"
    }
    return "AI 本轮已收尾（自己认为无法再推进）——已交接给你：${done}/${total} 步有结论${at}"
}

/** 交接时升级给人的那句话（纯函数）：与「停滞 / 超预算」同一处上屏，说清下一步怎么做 */
public func handoffEscalation(rows: ArrayList<MigrateRow>): String {
    let done = autoportConcludedCount(rows)
    let total = Int64(rows.size)
    return "这一轮 AI 已经自己收工，迁移没做完（${done}/${total}）：先把最后那条工具报错修掉再点「继续」，" +
        "或者直接接管；光等它不会自己再动。"
}

/**
 * AI 自动迁移的**监管状态**（命令层持有；页面轮询 `t2h:autoport_status` 读它）。
 *
 * 只记"人看得懂的那点东西"：跑到哪、第几次轮询、最近几次落档快照（给停滞判定用）。
 * 落档本身永远是真相来源——这里丢了也不影响结论（重启后重新读盘即可）。
 */
public class AutoPortState {
    public var active: Bool = false
    public var path: String = ""
    public var project: String = ""
    public var budget: Int64 = AUTOPORT_MAX_ITERATIONS
    public var minutes: Int64 = AUTOPORT_MAX_MINUTES
    public var polls: Int64 = 0
    public var history: ArrayList<String> = ArrayList<String>()
    /** 「正在跑工具」的起始时刻（毫秒；0 = 当前没有在跑工具）——给 busy 豁免算年龄 */
    public var busyStartMs: Int64 = 0

    public init() {}

    /**
     * 记一次「正在跑工具」，返回它已经持续了多少秒（第一次调用返回 0）。
     *
     * 时间由状态自己记，不去解析轨迹里的 `ts`：那是页面写的 ISO 字符串，
     * 解析它等于把停滞判定绑死在另一种格式上；这里只需要"多久没回音"。
     */
    public func noteBusy(nowMs: Int64): Int64 {
        if (busyStartMs <= 0) {
            busyStartMs = nowMs
            return 0
        }
        let ms = nowMs - busyStartMs
        if (ms <= 0) {
            return 0
        }
        return ms / 1000
    }

    /** 工具已结束 / 本轮不再 busy：清掉计时 */
    public func clearBusy(): Unit {
        busyStartMs = 0
    }

    /** 压入一次快照签名，只保留最后 [AUTOPORT_STALL_POLLS] 条 */
    public func pushSig(sig: String): Unit {
        history.add(sig)
        while (Int64(history.size) > AUTOPORT_STALL_POLLS) {
            history.remove(at: 0)
        }
        polls += 1
    }

    /**
     * 丢弃已有快照（但**保留** polls 计数）：agent 正在跑工具时调用。
     *
     * 为什么要清：单个长工具调用期间落档与轨迹都不动，这期间的签名会攒成一串相同值；
     * 工具一结束如果不清理，窗口里还留着那一串，下一次轮询就立刻判"停滞"。
     */
    public func clearHistory(): Unit {
        history.clear()
    }

    /** 清空（开始新一轮时） */
    public func reset(newPath: String, newProject: String, budgetNow: Int64, minutesNow: Int64): Unit {
        active = true
        path = newPath
        project = newProject
        budget = budgetNow
        minutes = minutesNow
        polls = 0
        history = ArrayList<String>()
        busyStartMs = 0
    }

    public func stop(): Unit {
        active = false
    }
}
