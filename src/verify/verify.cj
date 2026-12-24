package lingqu.verify

import lingqu.scanner.*
import lingqu.compiler.*
import std.collection.*
import stdx.encoding.json.*

/*
 * P6 验证与报告（T6-1 ~ T6-4）的纯函数层。
 *
 * 分工（与 port / compiler 两层一致）：
 *   · 本文件：**功能清单生成 + 可用率计算 + 报告渲染**，全是纯函数，可单测；
 *   · 命令层（`t2h:verify`，`src/main.cj`）：跑 hdc 采证据（截图 / hilog / faultlog）、
 *     读前面几轮落档的 scan / build / hap / deploy 结果，喂给本层，最后落盘。
 *
 * 三条口径先钉死，避免"数字好看但站不住"：
 *   ① **分母 = 移植验收项**（0.39.103 改，D-020）：装得上 / 起得来 / 渲染得出 / 前端资源进包 /
 *      IPC 与事件通道 / 平台能力有落地等价物。**原应用自己的业务功能不进分母**——
 *      逐条点永远点不完，缺网/缺配置也必然过不了，那不属移植职责。
 *      早先（0.39.89~0.39.102）曾把扫描到的每条 IPC 命令都当"核心功能"塞进分母，
 *      结果 note-gen-2 算出 4/16 = 25%，分母还挂着 169 项未测——**分母做不完，≥80% 就永远悬着**。
 *   ② **未测记未测**：`unknown` **不进分母**，但必须显式计数（`notVerified`）并写进报告与界面。
 *      少了这个数，"只测了 2 项、通过 2 项 = 100%"就会被读成"全都可用"。
 *   ③ **平台限制要拿"降级落地"换**：一处平台 API 只有在**工程里真的写了替代实现**时，
 *      才允许记 `limit` 并剔出分母；否则它的功能判 `fail`
 *      （现场：OHOS 分支 `return None`，前端 `if (p)` 静默吞掉 ⇒ 按钮点了没反应）。
 *   另外 ④ **证据逐项挂**：每条清单项都有自己的证据列表，不搞一个总结数字糊过去。
 */

/** 一条功能清单项 */
public class CheckItem {
    /** 稳定 id（报告与跨轮次对比用，别随文案改） */
    public var id: String = ""
    public var title: String = ""
    /**
     * 条目类别：`gate`（装配步骤：编得过 / 装配过 / 起得来）或 `feature`（功能项明细）。
     * 可用率的分母只认 `feature`——这是 0.39.89 的口径修正点。
     */
    public var kind: String = "gate"
    /**
     * 责任分类（D-020，0.39.103）：**A4 的分母只认 `transplant`**。
     *
     * - `transplant`：移植该负责的事——装得上 / 起得来 / 渲染得出 / 前端资源进包 / IPC 通道通 /
     *   平台 API 有落地的等价实现 / 插件与事件登记清楚；
     * - `business`：**原应用自己的业务功能**（`feat:<IPC 命令>`，如 start_download、ai_json_request）。
     *   这类逐条点永远点不完，缺网/缺配置也必然过不了，**不属移植职责**，只统计条数；
     * - `smoke`：业务功能的真机冒烟点按（`feat:probe:*`），单列，**不计入移植通过率**。
     *
     * 为什么必须分开：把业务功能塞进分母，等于替原应用的 bug 背锅，而且分母永远做不完
     * （见 D-020 与 §4-63 第三态）。
     */
    public var category: String = "transplant"
    /** 判定：pass / fail / limit（平台限制）/ unknown（证据没采到） */
    public var verdict: String = ""
    /** 挂在这条上的证据（截图 / hilog / 落档文件 / 命令返回） */
    public var evidence: ArrayList<String> = ArrayList<String>()
    /** 给人看的补充说明（失败原因 / 限制原因） */
    public var note: String = ""

    public init(id: String, title: String) {
        this.id = id
        this.title = title
    }

    public func isPass(): Bool {
        return this.verdict == "pass"
    }

    public func isLimit(): Bool {
        return this.verdict == "limit"
    }

    public func toJson(): JsonObject {
        var o = JsonObject()
        o.put("id", JsonString(this.id))
        o.put("title", JsonString(this.title))
        // D-020：classified 必须落档——界面要靠它把"移植验收项 / 业务功能 / 冒烟"分开显示，
        // 缺了这个字段，回读落档就只能靠 id 前缀猜，迟早猜错（§4-60 的同类坑：字段没写=静默丢证据）
        o.put("kind", JsonString(this.kind))
        o.put("category", JsonString(this.category))
        o.put("verdict", JsonString(this.verdict))
        o.put("note", JsonString(this.note))
        var e = JsonArray()
        for (x in this.evidence) {
            e.add(JsonString(x))
        }
        o.put("evidence", e)
        return o
    }
}

/**
 * 生成清单的输入：全部来自前面几轮的落档（scan / build / hap / deploy / 真机采集）。
 *
 * 为什么不直接吃扫描器的类型：这一层要能在**没有工程**时也跑（只做真机侧报告），
 * 松耦合的入参让"清单规则"能被单测逐条覆盖，而不必搭一整套扫描 fixture。
 */
/**
 * 一处**按按钮文本**的真机点按实测（0.39.159）。
 *
 * 来源：`probe --auto` 写的 `.lingqu/verify/<工程>.probe.json` 里 `features` 的**非前缀键**
 * （`platform:` / `event:` 另有通道）。只进 `smoke` 单列，**不进 A4 分母**。
 */
public class SmokeProbeInput {
    public var text: String = ""
    public var verdict: String = ""
    public var note: String = ""

    public init(text: String, verdict: String, note: String) {
        this.text = text
        this.verdict = verdict
        this.note = note
    }
}

public class ChecklistInput {
    /** 扫描结果：命令 / 事件 / 插件 / 前端文件 / 平台 API 的条数（0 = 没扫过） */
    public var commandCount: Int64 = 0
    public var eventCount: Int64 = 0
    /**
     * 事件实测通道（0.39.133）：`<工程>.probe.json` 里以 `event:` 前缀登记的条目中判 pass 的条数。
     *
     * 为什么要有它：`events` 项原来两分支都写 `unknown`，**没有任何路径能判 pass**（与 note 里
     * "事件通路要逐条触发才算验证"自相矛盾，§4-136 同族）。事件不是"点一下某个按钮"，探针按文本
     * 点按的 `feat:probe:*` 覆盖不到它，所以单开一种键：`event:<事件名>`。
     */
    public var eventProbePass: Int64 = 0
    /** 实测触发过的事件名（进证据行，人能顺着复核） */
    public var eventProbeNames: ArrayList<String> = ArrayList<String>()
    public var pluginCount: Int64 = 0
    public var frontendCount: Int64 = 0
    public var platformCount: Int64 = 0
    /** 自研命令里"不可机械迁移"的比例线索：扫描给出的 blockers（阻塞项）条数 */
    public var blockerCount: Int64 = 0
    /** 交叉编译 + 前端指纹闸是否通过（`t2h:build` 落档） */
    public var buildOk: Bool = false
    public var assetOk: Bool = false
    /** 这一步**跑过没有**（落档存在）。缺了它，"跑了没过"会被报成"没跑过"（AGENTS §4-63） */
    public var hasBuild: Bool = false
    /** HAP 装配闸是否通过（`t2h:hap` 落档） */
    public var hapOk: Bool = false
    public var hasHap: Bool = false
    /**
     * 设备**现在**能不能用（0.39.154）：`hdc list targets` 里一台能用的都没有时为 true。
     *
     * 为什么要这个位：设备离线时 `deploy` 不会写"装上了"，`verify` 于是把 `launch` 判成
     * `fail`（理由「没装上」）——**「没跑」被写成「跑了没过」**（§4-63 同族），实测把 juCang
     * 的 83% 压成 50%。离线只能判「本次未测」，不能判失败。
     */
    public var deviceOffline: Bool = false
    /** HAP 装配的子判据：编出来了吗 / 签名了吗 / 闸门第一条失败说什么 */
    public var hapBuilt: Bool = false
    public var hapSigned: Bool = false
    public var hapFirstFailure: String = ""
    /** 真机部署：装上了 / 起来了 / hilog 无崩溃（`t2h:deploy` 落档） */
    public var installed: Bool = false
    public var started: Bool = false
    public var hilogHealthy: Bool = false
    /** 0.39.181：hilog 里是否捕到了 OnPageEnd（页面加载完成）。known=false 表示没采到（旧落档/无日志） */
    public var pageLoadedKnown: Bool = false
    public var pageLoaded: Bool = false
    /**
     * 0.39.224：deploy 落档里的窗口缺口（`R2-PORT-030` 的读数）。非空 ⇒ 页面加载了却可能不进任何路由，
     * **渲染未证实**（白页风险）。旧落档没有这个键 ⇒ 空串，结论与以前一致（不追溯推翻历史样本）。
     */
    public var windowUrlGap: String = ""
    /**
     * B2（0.39.241）：deploy 落档里的 ArkWeb 控制台 JS 报错（应用自己的错误页）。
     * 旧落档没有这个键 ⇒ 0/空串，结论与以前一致（不追溯推翻历史样本）。
     */
    public var consoleErrorCount: Int64 = 0
    public var consoleErrorFirst: String = ""
    /** 证据采集结果：截图张数、faultlog 里的崩溃记录数 */
    public var screenshotCount: Int64 = 0
    public var crashCount: Int64 = 0
    /**
     * 核心功能清单（A4 的分母）：来自 scan 的 `items.commands`，一条命令一个功能。
     * 为空时说明没扫过——这时只能退回旧的聚合口径，并且**必须在报告里说清"没覆盖功能"**。
     */
    public var features: ArrayList<FeatureInput> = ArrayList<FeatureInput>()
    /**
     * 真机**点按**实测（0.39.159）：`probe --auto` 把结论按**按钮文本**写进
     * `.lingqu/verify/<工程>.probe.json` 的 `features`。
     *
     * 为什么要它：`verify` 以前只消费 `platform:<符号>` 与 `event:<事件>` 两个前缀，
     * 按文本记的条目**没有任何消费方** ⇒「probe 完再 verify」是空操作（实测：8 条里 2 pass，
     * verify 的 `feat:*` 依旧全「未测」）。它单列 `category=smoke`、**不进 A4 分母**（D-020）。
     */
    public var smokeProbes: ArrayList<SmokeProbeInput> = ArrayList<SmokeProbeInput>()
    /** 平台 API 明细（scan 的 `items.platform`）：判"降级方案落地了吗"用 */
    public var platformItems: ArrayList<PlatformInput> = ArrayList<PlatformInput>()
}

/**
 * 一条**原应用的业务功能**（D-020：**不进 A4 分母**，只统计条数、供真机冒烟选点）。
 * 来源：scan 落档的 `items.commands`——每条 IPC 命令就是一个业务功能。
 *
 * 为什么不能拿业务功能当分母（0.39.103 用户指正）：每个应用上百条命令逐条点，永远验不完；
 * 没配网络、没配密钥、没登录，这些功能本来就跑不起来——**那不说明移植坏了**。
 * 分母只认移植验收项（装得上/起得来/渲染/通道/平台能力），见 D-020。
 */
/**
 * 纯函数：**已知的「鸿蒙上没有等价物」**平台能力 → 登记原因（空 = 不是已知缺口，仍按 fail 处理）。
 *
 * 0.39.178（用户点破）：HuLa 上次迁移失败的真因之一是音频族（`alsa-sys ← alsa ← cpal ←
 * tauri-plugin-mic-recorder / rodio`）——鸿蒙没有 ALSA。这类"平台压根没这能力"与"我们有降级但没落地"
 * 是两件事：前者不是移植缺陷，按 D-020 记 limit 并写明原因；后者才是 fail（§4-191：不许拿 limit 藏问题）。
 *
 * 判据只认**能力名**（crate / API 符号），不猜业务语义；新增同类缺口就在这张表里加一条。
 */
public func platformLimitReasonOf(name: String): String {
    // 音频族：录音 / 放音（ALSA 是 Linux 桌面才有的音频后端，鸿蒙侧要 ArkTS AudioKit 桥）
    if (name.contains("cpal") || name.contains("alsa") || name.contains("rodio") ||
        name.contains("mic_recorder") || name.contains("mic-recorder")) {
        return "OHOS 无 ALSA 音频后端（录音/放音需 ArkTS AudioKit 桥；deps 规则 R2-DEPS-017 已把音频族移出 OHOS 目标）"
    }
    return ""
}

public class FeatureInput {
    /** IPC 命令名（`pick_folder` / `start_download` …），也是清单项 id 的后半段 */
    public var commandName: String = ""
    /** 给人看的中文名；空则回落到命令名 */
    public var title: String = ""
    /** 该功能命中的平台 API（如 `rfd::FileDialog`）；空 = 没命中，纯纯的自研逻辑 */
    public var degradedApi: String = ""
    /** 降级方案是否**在工程里真的落地了**（判据：OHOS 分支不是只 `return None`） */
    public var fallbackLanded: Bool = false
    /** 人工实测结论：`pass` / `fail` / 空 = 没测过（人的实测永远优先于推断） */
    public var humanVerdict: String = ""
    /**
     * **真机实测**结论：`pass` / `fail` / 空 = 没实测过。
     *
     * 来源是 `<工程>/.lingqu/verify/<工程>.probe.json`（我们自己在真机上点按取证后落的档）。
     * 和 `humanVerdict` 分开存是**故意的**：A3 数的是"人被打扰几次"，我们自己的探针不该虚增它，
     * 但它的证据强度高于任何静态推断（点了有没有响应是事实，代码看起来像什么只是推断）。
     */
    public var probeVerdict: String = ""
    /** 实测时看到了什么（进条目 note，别只留一个 pass/fail） */
    public var probeNote: String = ""
    /** 实测证据路径（截图 / 版面树 dump），落进条目的 evidence 供复核 */
    public var probeEvidence: ArrayList<String> = ArrayList<String>()
    /** 桥用的 ArkTS 分发 cmd 名（空 = 这条命令不走桥） */
    public var bridgeCmd: String = ""
    /**
     * 桥**只写了一半**的说明（空 = 没问题 / 不走桥）。
     *
     * 这是"Rust 调了 `call_arkts("x")`，但 ArkTS 没有 `case "x"`"那种情形：静态看像落地了、
     * `cargo build` 也 exit=0，真机点了却毫无反应（`cargo` 不审 ArkTS）。§4-162。
     */
    public var bridgeMissing: String = ""

    public init(commandName: String, title: String) {
        this.commandName = commandName
        this.title = title
    }
}

/** 一处平台 API 的降级落地情况（scan 的 `items.platform`，一处一条） */
public class PlatformInput {
    public var name: String = ""
    /** 扫描判定：降级 / 改造 / 不适用 */
    public var verdict: String = ""
    /** 降级方案落地了吗——**只有落地了才允许把这一处记成"平台限制"** */
    public var fallbackLanded: Bool = false
    /** 为什么这么判（落档里要能自证，别只留一个布尔） */
    public var note: String = ""
    /**
     * 第一处命中位置（`src-tauri/src/lib.rs:157`）。
     *
     * 用途只有一个：**没有任何 IPC 命令命中它**时（`app_data_dir` 常出现在 setup/辅助函数里），
     * 靠这行去源码里找"它所在的那个函数在鸿蒙侧有没有落地实现"。没有它就只能判"无法判定"，
     * 而"无法判定"会被算成"降级没落地"——habit-tree 的 `app_data_dir` 就是这么被误判的（0.39.107）。
     */
    public var site: String = ""

    public init(name: String) {
        this.name = name
    }
}

/**
 * 判一段 OHOS 分支实现是不是**等于没实现**（只 `return None` / `todo!()` / 空）。
 *
 * 这是"降级方案落地了吗"的判据本体。现场（m3u8dl-tauri 的 `commands.rs`）：
 *
 * ```
 * #[cfg(all(target_os = "linux", target_env = "ohos"))]
 * pub async fn pick_m3u8_file() -> Option<String> { None }     // ← 等于没实现
 * ```
 *
 * 前端 `if (p) { ... }` 拿到 `None` 就静默什么都不做 ⇒ 用户点按钮没反应、也不报错。
 * 纯函数，便于单测（不碰文件系统）。
 */
public func ohosStubOnly(body: String): Bool {
    // 只看"有没有真的写点东西"：注释、空白、分号、花括号都不算实现
    let code = compactCode(body)
    if (code.size == 0) {
        return true
    }
    // 直接占位宏：写了等于没写
    if (code.contains("todo!(") || code.contains("unimplemented!(") || code.contains("unreachable!(")) {
        return true
    }
    // 常量返回 None：现场写法有 `None` / `return None;` / `Ok(None)`（返回 Result 的命令）几种
    if (unwrapToValue(code) == "None") {
        return true
    }
    return false
}

/** 剥掉 `return` 与 `Ok(...)` / `Some(...)` / `Err(...)` 外壳，取到最里层的值表达式 */
func unwrapToValue(code: String): String {
    var s = code
    while (s.startsWith("return")) {
        s = s[6..s.size]
    }
    var guard = 0
    while (guard < 4) {
        guard += 1
        if (s.endsWith("()") && (s.startsWith("None(") || s.startsWith("Some("))) {
            // None() / Some() 这种"带空括号的常量返回"
            s = s[0..s.size - 2]
            continue
        }
        let wrapped = s.startsWith("Ok(") || s.startsWith("Some(") || s.startsWith("Err(")
        // 前缀长度各不相同：Ok( = 3、Err( = 4、Some( = 5，不能统一切 3 个字符（#16）
        var prefixLen: Int64 = 0
        if (s.startsWith("Ok(")) {
            prefixLen = 3
        } else if (s.startsWith("Err(")) {
            prefixLen = 4
        } else if (s.startsWith("Some(")) {
            prefixLen = 5
        }
        if (wrapped && s.endsWith(")") && outerParenMatchesOf(s, prefixLen - 1)) {
            s = s[prefixLen..s.size - 1]
            continue
        }
        if (s.startsWith("return")) {
            s = s[6..s.size]
            continue
        }
        break
    }
    return s
}

/** 从 `open` 处的 `(` 起算，末尾的 `)` 是否恰好与它配对（避免 `Ok(a) + Ok(b)` 被误剥） */
func outerParenMatchesOf(s: String, open: Int64): Bool {
    let bytes = s.toArray()
    if (open < 0 || open >= Int64(bytes.size) || bytes[open] != 40u8) {
        return false
    }
    var depth: Int64 = 0
    var i = open
    while (i < Int64(bytes.size)) {
        if (bytes[i] == 40u8) {
            depth += 1
        } else if (bytes[i] == 41u8) {
            depth -= 1
            if (depth == 0) {
                return i == Int64(bytes.size) - 1
            }
        }
        i += 1
    }
    return false
}

/** 去掉空白、分号与花括号、以及 `//` 行注释（判"空壳实现"前的归一化） */func compactCode(s: String): String {
    let out = ArrayList<Byte>()
    var inLineComment = false
    var i = 0
    while (i < s.size) {
        let c = s[i]
        if (inLineComment) {
            // 换行结束行注释；换行本身也丢掉（它不携带语义）
            if (c == 10) {
                inLineComment = false
            }
            i += 1
            continue
        }
        if (c == 47 && i + 1 < s.size && s[i + 1] == 47) {
            inLineComment = true
            i += 2
            continue
        }
        if (c == 32 || c == 9 || c == 13 || c == 10 || c == 59 || c == 123 || c == 125) {
            i += 1
            continue
        }
        out.add(c)
        i += 1
    }
    return asciiSafeOf(out.toArray())
}

/**
 * 宽容解码（0.39.122）：样本源码可能是 **GBK / 非 UTF-8**（中文注释极常见），
 * 逐字节硬解会抛 `IllegalArgumentException: Invalid utf8 byte sequence`——
 * 2026-11-19 EcoPaste 真机 `verify` 就死在这里（§4-113 / §4-116 同族）。
 *
 * 本函数只用来"看代码形状"（查空壳实现），所以**只保留 ASCII、非 ASCII 换 `?`**：
 * 丢掉中文不影响判据，但保住"不抛"这条底线。
 */
func asciiSafeOf(bytes: Array<Byte>): String {
    let out = ArrayList<Byte>()
    for (b in bytes) {
        if (b < 128) {
            out.add(b)
        } else {
            out.add(UInt8(63))
        }
    }
    return String.fromUtf8(out.toArray())
}

/** 从 `from` 起找 `sub` 的字节位置（找不到给 -1；不依赖 String.indexOf 的参数形态） */
func findFrom(s: String, sub: String, from: Int64): Int64 {
    let n = s.size
    let m = sub.size
    if (m == 0 || m > n) {
        return -1
    }
    var i = if (from < 0) { 0 } else { from }
    while (i + m <= n) {
        var k = 0
        while (k < m && s[i + k] == sub[k]) {
            k += 1
        }
        if (k == m) {
            return i
        }
        i += 1
    }
    return -1
}

/**
 * 取 `openBrace` 处花括号包裹的**函数体文本**（不含花括号本身）。
 *
 * 只跳字符串字面量，不认 `'` 字符字面量——Rust 里 `&'static str` 的撇号会被当成"字符常量开头"
 * 从而把后面一大段吞掉，反而更糟。本项目判据只需体里"有没有真实现"，不对花括号做严格语法解析。
 */
func bodyRangeOf(s: String, openBrace: Int64): (Int64, Int64) {
    var depth: Int64 = 0
    var i = openBrace
    let start = openBrace + 1
    var inStr = false
    while (i < s.size) {
        let c = s[i]
        if (inStr) {
            if (c == 92) {
                i += 2
                continue
            }
            if (c == 34) {
                inStr = false
            }
            i += 1
            continue
        }
        if (c == 34) {
            inStr = true
            i += 1
            continue
        }
        if (c == 123) {
            depth += 1
        }
        if (c == 125) {
            depth -= 1
            if (depth == 0) {
                return (start, i)
            }
        }
        i += 1
    }
    return (start, s.size)
}

/** `fnName` 前最近的一条 `#[cfg(...)]` 属性文本（没有给 ""） */
func lastCfgAttrOf(attr: String): String {
    var best: Int64 = -1
    var i = findFrom(attr, "#[cfg(", 0)
    while (i >= 0) {
        best = i
        i = findFrom(attr, "#[cfg(", i + 1)
    }
    if (best < 0) {
        return ""
    }
    return attr[best..]
}

/** 一条实现：(是不是鸿蒙分支, 函数体文本) */
public class FnImpl {
    public var isOhos: Bool = false
    public var body: String = ""

    public init() {}
}

/**
 * 把源码里同名函数的**所有**实现摆出来（桌面一套、鸿蒙一套各自带 cfg 属性）。
 *
 * 现场形态（m3u8dl-tauri `commands.rs`）：
 * ```
 * #[cfg(not(all(target_os = "linux", target_env = "ohos")))]  pub async fn pick_folder() -> ... { rfd::... }
 * #[cfg(all(target_os = "linux", target_env = "ohos"))]       pub async fn pick_folder() -> ... { None }
 * ```
 * 注意 `not(...)` 里也含 `ohos` 字样，所以判"鸿蒙分支"必须是 **含 ohos 且不含 not(**
 * ——否则桌面实现会被误认成鸿蒙实现，判据直接反了。
 */
/**
 * 按字节区间切片，但**边界自动落到 UTF-8 字符起始处**。
 *
 * 2026-11-19 真机实测：`fnImplsOf` 直接 `src[a..b]` 切源码，而样本源码里有中文注释，
 * 一旦切在多字节字符中间就抛 `IllegalArgumentException: Invalid utf8 byte sequence`——
 * EcoPaste 的 `read_clipboard` 那条就是这么把整个 `verify` 打挂的（§4-113 同族）。
 */
func safeSliceOf(s: String, from: Int64, to: Int64): String {
    let bytes = s.toArray()
    var a = if (from < 0) { 0 } else { from }
    var b = if (to > bytes.size) { bytes.size } else { to }
    // 起点右移：跳过续字节（0x80..0xBF），让 a 落在字符首字节
    while (a > 0 && a < bytes.size && bytes[a] >= 128 && bytes[a] <= 191) {
        a += 1
    }
    // 终点左移：同理，别切在续字节上
    while (b > a && b < bytes.size && bytes[b] >= 128 && bytes[b] <= 191) {
        b -= 1
    }
    if (b <= a) {
        return ""
    }
    return s[a..b]
}

public func fnImplsOf(src: String, fnName: String): ArrayList<FnImpl> {
    let impls = ArrayList<FnImpl>()
    let needle = "fn " + fnName
    var i = findFrom(src, needle, 0)
    while (i >= 0) {
        let after = i + needle.size
        var nameEnds = false
        if (after < src.size) {
            let c = src[after]
            // 后面必须是 ( < 空白 之一，避免 pick_folder 撞上 pick_folder_extra
            if (c == 40 || c == 60 || c == 32 || c == 10 || c == 13 || c == 9) {
                nameEnds = true
            }
        }
        if (nameEnds) {
            // 属性区只从**上一个条目结束处**算起：往前找到最近的 `}`（上一条 fn 的收尾）就停。
            // 否则 600 字节窗口会把上一条函数的 `#[cfg(...)]` 圈进来——实测让"没有 cfg 的函数"
            // 被误判成鸿蒙分支（判据整个反过来），用例 testOhosImplStubOnlyReadsRealSourceShape 钉住。
            let lookback = if (i > 600) { i - 600 } else { 0 }
            var attrStart = lookback
            var j = i - 1
            while (j >= lookback) {
                if (src[j] == 125) {
                    attrStart = j + 1
                    break
                }
                j -= 1
            }
            let attr = safeSliceOf(src, attrStart, i)
            let cfg = lastCfgAttrOf(attr)
            let brace = findFrom(src, "{", i)
            if (brace >= 0) {
                let (bs, be) = bodyRangeOf(src, brace)
                let impl = FnImpl()
                impl.isOhos = cfg.contains("ohos") && !cfg.contains("not(")
                impl.body = safeSliceOf(src, bs, be)
                impls.add(impl)
            }
        }
        i = findFrom(src, needle, i + needle.size)
    }
    return impls
}

/**
 * 这个命令在鸿蒙侧是不是**空壳**（= 降级方案没落地）。
 *
 * 三种都算空壳：没有鸿蒙分支（桌面实现直接被 cfg 掉，鸿蒙上根本没这功能）、
 * 有鸿蒙分支但体是 `None`/`todo!()`、连函数都找不到。
 */
public func ohosImplStubOnly(src: String, fnName: String): Bool {
    let impls = fnImplsOf(src, fnName)
    var hasOhos = false
    var allStub = true
    for (im in impls) {
        if (im.isOhos) {
            hasOhos = true
            if (!ohosStubOnly(im.body)) {
                allStub = false
            }
        }
    }
    if (!hasOhos) {
        return true
    }
    return allStub
}

/** 这个命令的**桌面实现**里有没有出现任一平台 API 名（= 它会碰到平台专有能力） */
public func touchesAnyApi(src: String, fnName: String, apiNames: ArrayList<String>): Bool {
    return firstApiHitIn(src, fnName, apiNames) != ""
}

/** 命中的**第一个**平台 API 名（没命中给 ""）——清单里点名用，别只写"命中平台 API" */
public func firstApiHitIn(src: String, fnName: String, apiNames: ArrayList<String>): String {
    for (im in fnImplsOf(src, fnName)) {
        if (im.isOhos) {
            continue
        }
        for (api in apiNames) {
            if (api != "" && platformApiUsedInBody(api, im.body)) {
                return api
            }
        }
    }
    return ""
}

/**
 * 行内 `fn xxx(` 的 `xxx`（没有给 ""）。
 *
 * 只认 `fn` 前面是行首或空白，避免 `myfn(` / `xxxfn(` 撞上；跳过纯注释行。
 * 纯函数，便于单测（不碰文件系统）。
 */
public func fnNameOfLine(line: String): String {
    let t = line.trimAscii()
    if (t.startsWith("//") || t.startsWith("*")) {
        return ""
    }
    var from: Int64 = 0
    while (from < t.size) {
        let at = findFrom(t, "fn ", from)
        if (at < 0) {
            return ""
        }
        var ok = at == 0
        if (at > 0) {
            let prev = t[at - 1]
            ok = prev == 32 || prev == 9
        }
        if (ok) {
            let start = at + 3
            var j = start
            while (j < t.size && isIdentByteOf(t[j])) {
                j += 1
            }
            if (j > start) {
                return t[start..j]
            }
        }
        from = at + 3
    }
    return ""
}

func isIdentByteOf(b: Byte): Bool {
    if (b >= 97 && b <= 122) {
        return true
    }
    if (b >= 65 && b <= 90) {
        return true
    }
    if (b >= 48 && b <= 57) {
        return true
    }
    return b == 95
}

/** 命中行（1 基行号）所属函数名（往前找最近的 `fn` 声明；找不到给 ""） */
public func enclosingFnOf(src: String, lineNo: Int64): String {
    let lines = src.split("\n", -1)
    var i = if (lineNo > lines.size) { lines.size - 1 } else { lineNo - 1 }
    while (i >= 0) {
        let nm = fnNameOfLine(lines[i])
        if (nm != "") {
            return nm
        }
        i -= 1
    }
    return ""
}

/**
 * 命中行所属函数是不是**桌面专用**（上方属性区里有 `#[cfg(...)]` 且同时含 `not(` 与 `ohos`）。
 *
 * 这类函数在鸿蒙上压根不编译，命中点不构成"降级没落地"——
 * 典型现场：habit-tree `save_target_dir` 是 `#[cfg(not(target_env = "ohos"))]`。
 */
public func fnDesktopOnlyOf(src: String, lineNo: Int64): Bool {
    let lines = src.split("\n", -1)
    var i = if (lineNo > lines.size) { lines.size - 1 } else { lineNo - 1 }
    var fnIdx: Int64 = -1
    while (i >= 0) {
        if (fnNameOfLine(lines[i]) != "") {
            fnIdx = i
            break
        }
        i -= 1
    }
    if (fnIdx < 0) {
        return false
    }
    var j = fnIdx - 1
    while (j >= 0) {
        let t = lines[j].trimAscii()
        if (t == "") {
            j -= 1
            continue
        }
        if (!t.startsWith("#[")) {
            break
        }
        if (cfgAttrExcludesOhosOf(t)) {
            return true
        }
        j -= 1
    }
    return false
}

/**
 * 一条 `#[cfg(...)]` 属性是不是**把鸿蒙排除在外**（0.39.167 抽出单点，`fnDesktopOnlyOf` 与
 * `moduleGateExcludesOhosOf` 共用）。
 *
 * 两种真实写法都要认：
 *  - `#[cfg(not(target_env = "ohos"))]`（本项目注入的形态）；
 *  - `#[cfg(target_os = "windows")]` / `"macos"`（EcoPaste `is_scheduled_task_exists` 与
 *    `apps_registry.rs` 的 `mod macos`）——鸿蒙上同样不编译，不算"没落地"。
 * **不能**把 `target_os = "linux"` / `cfg(unix)` 当桌面专属——鸿蒙的 target_os 也是 linux、也是 unix。
 */
// ---- cfg 表达式在鸿蒙 release 目标下的三值求值（0.39.236）----
// 目标假设：target_os = "linux"、target_env = "ohos"、unix = true、windows/macos = false、
// test = false（出货代码）。未知谓词（feature = "…" 等）按 unknown 处理，**不**当作排除。
// 旧实现是子串启发式，把 `#[cfg(not(target_os = "windows"))]` 也当成「排除了鸿蒙」——
// 而 `not(windows)` 在鸿蒙上恰恰为真（target_os = "linux"），反过来漏判成「已落地」（假绿）。
let CFG_FALSE: Int64 = 0
let CFG_TRUE: Int64 = 1
let CFG_UNKNOWN: Int64 = 2

func cfgBalancedOuterOf(s: String): Bool {
    var depth: Int64 = 0
    var i: Int64 = 0
    while (i < s.size) {
        let c = s[i]
        if (c == 40) {
            depth += 1
        } else if (c == 41) {
            depth -= 1
            if (depth == 0 && i < s.size - 1) {
                return false
            }
        }
        i += 1
    }
    return depth == 0
}

func cfgSplitArgsOf(s: String): ArrayList<String> {
    let out = ArrayList<String>()
    var depth: Int64 = 0
    var start: Int64 = 0
    var i: Int64 = 0
    while (i < s.size) {
        let c = s[i]
        if (c == 40) {
            depth += 1
        } else if (c == 41) {
            depth -= 1
        } else if (c == 44 && depth == 0) {
            out.add(s[start..i].trimAscii())
            start = i + 1
        }
        i += 1
    }
    let tail = s[start..s.size].trimAscii()
    if (tail.size > 0) {
        out.add(tail)
    }
    return out
}

func cfgEvalAtomOf(atom: String): Int64 {
    let a = atom.trimAscii()
    if (a == "windows" || a == "macos" || a == "test") {
        return CFG_FALSE
    }
    if (a == "unix") {
        return CFG_TRUE
    }
    let eq = findFrom(a, "=", 0)
    if (eq < 0) {
        return CFG_UNKNOWN
    }
    let key = a[0..eq].trimAscii()
    var val = a[eq + 1..a.size].trimAscii()
    if (val.size >= 2 && val[0] == 34 && val[val.size - 1] == 34) {
        val = val[1..val.size - 1]
    }
    if (key == "target_os") {
        return if (val == "linux") { CFG_TRUE } else { CFG_FALSE }
    }
    if (key == "target_env") {
        return if (val == "ohos") { CFG_TRUE } else { CFG_FALSE }
    }
    if (key == "target_family") {
        return if (val == "unix") { CFG_TRUE } else { CFG_FALSE }
    }
    return CFG_UNKNOWN
}

func cfgEvalExprOf(expr: String): Int64 {
    var s = expr.trimAscii()
    var guard = 0
    while (guard < 8 && s.size >= 2 && s[0] == 40 && s[s.size - 1] == 41 && cfgBalancedOuterOf(s)) {
        s = s[1..s.size - 1].trimAscii()
        guard += 1
    }
    for (fn in ["not", "any", "all"]) {
        let head = fn + "("
        if (s.startsWith(head) && s.endsWith(")")) {
            let inner = s[head.size..s.size - 1]
            let args = cfgSplitArgsOf(inner)
            if (fn == "not") {
                if (args.size <= 0) {
                    return CFG_UNKNOWN
                }
                let v = cfgEvalExprOf(args[0])
                if (v == CFG_TRUE) {
                    return CFG_FALSE
                }
                if (v == CFG_FALSE) {
                    return CFG_TRUE
                }
                return CFG_UNKNOWN
            }
            var unknown = false
            if (fn == "any") {
                for (a in args) {
                    let v = cfgEvalExprOf(a)
                    if (v == CFG_TRUE) {
                        return CFG_TRUE
                    }
                    if (v == CFG_UNKNOWN) {
                        unknown = true
                    }
                }
                return if (unknown) { CFG_UNKNOWN } else { CFG_FALSE }
            }
            for (a in args) {
                let v = cfgEvalExprOf(a)
                if (v == CFG_FALSE) {
                    return CFG_FALSE
                }
                if (v == CFG_UNKNOWN) {
                    unknown = true
                }
            }
            return if (unknown) { CFG_UNKNOWN } else { CFG_TRUE }
        }
    }
    return cfgEvalAtomOf(s)
}

public func cfgAttrExcludesOhosOf(attr: String): Bool {
    if (!attr.contains("cfg")) {
        return false
    }
    let i = findFrom(attr, "#[cfg(", 0)
    if (i < 0) {
        return false
    }
    let j = findFrom(attr, ")]", i)
    if (j < 0) {
        return false
    }
    return cfgEvalExprOf(attr[i + 6..j]) == CFG_FALSE
}

/** 紧邻某一行上方的属性行（跳过空行与注释行；纯函数） */
func attrsDirectlyAboveOf(lines: Array<String>, idx: Int64): ArrayList<String> {
    let out = ArrayList<String>()
    var j = idx - 1
    while (j >= 0) {
        let t = lines[j].trimAscii()
        if (t == "" || t.startsWith("///") || t.startsWith("//!") || t.startsWith("//") ||
            t.startsWith("*") || t.startsWith("/*")) {
            j -= 1
            continue
        }
        if (t.startsWith("#[")) {
            out.add(t)
            j -= 1
            continue
        }
        break
    }
    return out
}

/**
 * 命中行是不是落在**内层 cfg 块 / 语句级 cfg** 排除鸿蒙的代码里（0.39.236）。
 *
 * 旧判据只看「函数头上」的属性和 `mod { }` 块：`#[cfg(windows)] { … }`、`#[cfg(all(target_os = "linux",
 * not(target_env = "ohos")))] { … }` 这种**函数体内的整块门控**识别不到，cc-switch 实测把
 * 5 处鸿蒙根本不编译的代码算成缺口（§4-157 同族：观测缺陷当功能缺陷）。
 */
public func siteInCfgExcludedBlockOf(src: String, lineNo: Int64): Bool {
    let lines = src.split("\n", -1)
    if (lineNo < 1 || lineNo > lines.size) {
        return false
    }
    let li = lineNo - 1
    for (a in attrsDirectlyAboveOf(lines, li)) {
        if (cfgAttrExcludesOhosOf(a)) {
            return true
        }
    }
    let stack = ArrayList<Int64>()
    var i: Int64 = 0
    while (i <= li) {
        let bytes = lines[i].toArray()
        var inStr = false
        var j: Int64 = 0
        while (j < bytes.size) {
            let b = bytes[j]
            if (b == 34) {
                inStr = !inStr
            } else if (!inStr && b == 47 && j + 1 < bytes.size && bytes[j + 1] == 47) {
                break
            } else if (!inStr && b == 123) {
                stack.add(i)
            } else if (!inStr && b == 125) {
                if (stack.size > 0) {
                    stack.remove(at: stack.size - 1)
                }
            }
            j += 1
        }
        i += 1
    }
    for (openIdx in stack) {
        for (a in attrsDirectlyAboveOf(lines, openIdx)) {
            if (cfgAttrExcludesOhosOf(a)) {
                return true
            }
        }
        if (lines[openIdx].trimAscii() == "{") {
            var k = openIdx - 1
            while (k >= 0) {
                let tk = lines[k].trimAscii()
                if (tk == "" || tk.startsWith("//")) {
                    k -= 1
                    continue
                }
                for (a in attrsDirectlyAboveOf(lines, k)) {
                    if (cfgAttrExcludesOhosOf(a)) {
                        return true
                    }
                }
                break
            }
        }
    }
    return false
}

/**
 * 命中行是不是在函数签名里（参数 / 返回类型中出现平台符号，而非函数体内的调用）。
 *
 * 现场（cc-switch）：`pub fn apply_account_env(cmd: &mut std::process::Command, …)` 与
 * `) -> Result<std::process::Command, String> {` 被 `std::process::Command` marker 命中，
 * 判成「函数没有落地的鸿蒙实现」——可它们只是给已有的 Command 设环境变量，根本没起进程。
 */
public func siteInFnSignatureOf(src: String, lineNo: Int64, apiName: String): Bool {
    let lines = src.split("\n", -1)
    if (lineNo < 1 || lineNo > lines.size) {
        return false
    }
    var i = lineNo - 1
    while (i >= 0) {
        if (fnNameOfLine(lines[i]) != "") {
            break
        }
        i -= 1
    }
    if (i < 0) {
        return false
    }
    var k = i
    while (k < lines.size) {
        let brace = findFrom(lines[k], "{", 0)
        if (brace >= 0) {
            if (k > lineNo - 1) {
                return true
            }
            if (k == lineNo - 1) {
                if (apiName == "") {
                    return false
                }
                let pos = findFrom(lines[k], apiName, 0)
                return pos >= 0 && pos < brace
            }
            return false
        }
        k += 1
    }
    return true
}

/**
 * 父模块文件里 `mod <stem>;` 的紧邻 `#[cfg(...)]` 是否把鸿蒙排除（含 test-only）。
 *
 * 现场：`#[cfg(target_os = "macos")] mod keychain;`、`#[cfg(all(test, unix))] mod agy_smoke_tests;`、
 * `#[cfg(windows)] pub(crate) mod hermes_wsl;` —— 整份模块在鸿蒙产物里不编译，可站点在子文件里，
 * 旧判据只看本文件内的 `mod x { }` 块，把它们全算成「没有落地的鸿蒙分支」。
 */
public func parentModuleDeclGateExcludesOhosOf(parentSrc: String, stem: String): Bool {
    let lines = parentSrc.split("\n", -1)
    let tail = "mod " + stem
    var i: Int64 = 0
    while (i < lines.size) {
        let t = lines[i].trimAscii()
        if (t.endsWith(";")) {
            let core = t[0..t.size - 1].trimAscii()
            if (core.endsWith(tail)) {
                let head = if (core.size > tail.size) {
                    core[0..core.size - tail.size].trimAscii()
                } else {
                    ""
                }
                if (head == "" || head == "pub" || head == "pub(crate)" || head == "pub(super)" ||
                    head == "pub(self)") {
                    for (a in attrsDirectlyAboveOf(lines, i)) {
                        if (cfgAttrExcludesOhosOf(a)) {
                            return true
                        }
                    }
                }
            }
        }
        i += 1
    }
    return false
}

/** 这一行是不是 Rust 的**声明**（`use` / `mod` / `extern crate`）——声明不是调用点。 */
func isRustDeclLineOf(t: String): Bool {
    return t.startsWith("use ") || t.startsWith("pub use ") || t.startsWith("mod ") ||
        t.startsWith("pub mod ") || t.startsWith("extern crate ")
}

/** 这一行是不是一条 `mod xxx {` 的开始（含 `pub mod` / `pub(crate) mod`）。 */
func isModOpenLineOf(t: String): Bool {
    if (!t.endsWith("{")) {
        return false
    }
    if (t.startsWith("mod ") || t.startsWith("pub mod ")) {
        return true
    }
    return t.startsWith("pub(") && t.contains(" mod ")
}

/**
 * 一行里 `{` 与 `}` 的净增量（跳过 `//` 注释之后的部分，字符串字面量里的括号不算结构）。
 * 用来做模块块的括号配对——模块级 `#[cfg]` 要判"这行在不在那个块里"。
 */
func braceDeltaOf(line: String): Int64 {
    let bytes = line.toArray()
    var delta: Int64 = 0
    var inStr = false
    var i: Int64 = 0
    while (i < bytes.size) {
        let b = bytes[i]
        if (b == 34) {
            inStr = !inStr
        } else if (!inStr && b == 47 && i + 1 < bytes.size && bytes[i + 1] == 47) {
            break
        } else if (!inStr && b == 123) {
            delta += 1
        } else if (!inStr && b == 125) {
            delta -= 1
        }
        i += 1
    }
    return delta
}

/** 从 `{` 所在行（0 基下标）往后找配对的收尾行；括号不配平给 -1。 */
func blockEndLineNoOf(lines: Array<String>, openIdx: Int64): Int64 {
    var depth: Int64 = 0
    var i = openIdx
    while (i < lines.size) {
        depth += braceDeltaOf(lines[i])
        if (depth <= 0) {
            return i
        }
        i += 1
    }
    return -1
}

/**
 * 命中行所属**模块**是不是在鸿蒙上不编译（0.39.167）。
 *
 * `fnDesktopOnlyOf` 只看紧邻函数上方的属性；而 EcoPaste 的 macOS 专属代码是
 * `#[cfg(target_os = "macos")] mod macos { … }` —— 属性挂在模块上、隔着上百行，
 * 于是 `localized_bundle_name`（跑 `/usr/bin/mdls`）被冤枉成"没有鸿蒙实现"。
 * 判法：往上找**块范围覆盖这一行**的 `mod` 声明（括号配对确认覆盖），再看它的属性区；
 * 嵌套 mod 继续往上（外层 cfg 同样能排除鸿蒙）。
 */
public func moduleGateExcludesOhosOf(src: String, lineNo: Int64): Bool {
    let lines = src.split("\n", -1)
    var i = if (lineNo > lines.size) { lines.size - 1 } else { lineNo - 1 }
    while (i >= 0) {
        if (isModOpenLineOf(lines[i].trimAscii()) && blockEndLineNoOf(lines, i) >= lineNo - 1) {
            var j = i - 1
            while (j >= 0) {
                let a = lines[j].trimAscii()
                if (a == "") {
                    j -= 1
                    continue
                }
                if (!a.startsWith("#[")) {
                    break
                }
                if (cfgAttrExcludesOhosOf(a)) {
                    return true
                }
                j -= 1
            }
        }
        i -= 1
    }
    return false
}

/**
 * 函数**体内**有没有落地的鸿蒙分支块。
 *
 * `fnImplsOf` 只认"整个函数被 `#[cfg(...)]` 包裹"的写法（m3u8dl-tauri 的 pick_folder 是那种），
 * 但现场还有一半写法是**一个函数、体内两块 cfg**（habit-tree 的 resolve_app_data_dir）：
 *
 * ```
 * fn resolve_app_data_dir(app: &tauri::App) -> Result<PathBuf, tauri::Error> {
 *     #[cfg(target_env = "ohos")]
 *     {
 *         Ok(PathBuf::from("/data/storage/el2/base/files"))
 *     }
 *     #[cfg(not(target_env = "ohos"))]
 *     {
 *         app.path().app_data_dir()
 *     }
 * }
 * ```
 *
 * 这种形态 `ohosImplStubOnly` 判不出来（函数本身没有 cfg），于是一个**已经落地**的
 * 降级方案会被判成"没有鸿蒙实现"。纯函数，便于单测。
 */
public func hasLandedOhosBlockIn(body: String): Bool {
    let marker = "#[cfg("
    var i = findFrom(body, marker, 0)
    while (i >= 0) {
        let close = findFrom(body, ")]", i)
        if (close >= 0) {
            let attr = body[i..close + 2]
            // `not(...)` 里也含 ohos 字样——那是桌面分支，不能当鸿蒙分支（同 fnImplsOf 的口径）
            if (attr.contains("ohos") && !attr.contains("not(")) {
                let brace = findFrom(body, "{", close + 2)
                if (brace >= 0) {
                    let (bs, be) = bodyRangeOf(body, brace)
                    if (!ohosStubOnly(body[bs..be])) {
                        return true
                    }
                }
            }
        }
        i = findFrom(body, marker, i + marker.size)
    }
    // 0.39.133：`cfg!(target_env = "ohos")` **宏**形态（编译期布尔）也要认。
    // 现场（EcoPaste）：`install_early_panic_hook` 写的是
    //   `let p = if cfg!(target_env = "ohos") { 沙箱路径 } else { temp_dir() };`
    // 只认 `#[cfg(...)]` 属性时它被冤枉成"没有鸿蒙分支"——而它恰恰是鸿蒙上唯一能留下
    // 早期 panic 栈的手段（§4-141 同族：判"有没有落地"要认多种形态，不能只认一种写法）。
    let mac = "cfg!("
    var j = findFrom(body, mac, 0)
    while (j >= 0) {
        let close = findFrom(body, ")", j)
        if (close >= 0) {
            let arg = body[j..close + 1]
            if (arg.contains("ohos") && !arg.contains("not(")) {
                let brace = findFrom(body, "{", close + 1)
                if (brace >= 0) {
                    let (ms, me) = bodyRangeOf(body, brace)
                    if (!ohosStubOnly(body[ms..me])) {
                        return true
                    }
                }
            }
        }
        j = findFrom(body, mac, j + mac.size)
    }
    return false
}

/**
 * 一处平台 API 命中点**算不算缺口**（= 降级方案没落地）。返回 (是缺口, 为什么)。
 *
 * 判序（0.39.107）：桌面专用函数 → 不算缺口（鸿蒙上不编译这段）；
 * 所在函数有落地的鸿蒙实现 → 不算缺口；其余（含"压根没有鸿蒙分支"）→ 算缺口。
 *
 * 为什么需要它：`app_data_dir` 这类平台 API 常出现在 setup / 辅助函数里，**没有 IPC 命令命中**，
 * 旧判据直接落"无法判定 → 没落地"，于是明明 `resolve_app_data_dir()` 在鸿蒙上返回沙箱路径，
 * 移植项 `platform-api` 还是判 fail。
 */
/**
 * 函数体里「路径限定调用」的末段函数名（候选 helper）：`core::paths::app_data_dir(` → `app_data_dir`。
 *
 * 只认 `::` 紧邻的标识符（Rust 的路径调用），**不认**方法调用（`.app_data_dir(`）与裸调用——
 * 后两者噪声太大：tauri 的 `app.path().app_data_dir()` 是平台 API 本身，工程源码里不会有它的定义。
 * 泛型 `foo::<T>(` 的 `(` 前不是标识符，自然跳过。纯函数，便于单测。
 */
public func helperCallNamesIn(body: String): ArrayList<String> {
    let out = ArrayList<String>()
    var i: Int64 = 0
    while (i < body.size) {
        if (body[i] == 40) { // '('
            var e = i - 1
            while (e >= 0 && isIdentByteOf(body[e])) {
                e -= 1
            }
            let s = e + 1
            if (i > s && s >= 2 && body[s - 1] == 58 && body[s - 2] == 58) { // "::"
                var nb = ArrayList<Byte>()
                var k = s
                while (k < i) {
                    nb.add(body[k])
                    k += 1
                }
                let nm = String.fromUtf8(nb.toArray())
                if (!out.contains(nm)) {
                    out.add(nm)
                }
            }
        }
        i += 1
    }
    return out
}

/**
 * 同上，但**裸调用也认**（0.39.131 起给"追第二层"用）。
 *
 * `helperCallNamesIn` 只收路径限定调用（`foo::bar(`），这在命令层够用；可 helper 体内的调用
 * 常常是裸的（EcoPaste 的 `app_data_dir()` 里就是 `bootstrap_dir()?`），只认路径限定 ⇒
 * 第二层永远抽不出来，两层间接落地还是被判空壳。这里放宽到裸调用，靠三件事压噪声：
 * ① 排除方法调用（标识符前面是 `.`）；② 排除语言关键字/常见构造器；③ 最终仍靠
 * `helperSrcs` 只收**工程内真实定义**的函数来兜底。
 */
public func helperCallNamesInLoose(body: String): ArrayList<String> {
    let out = ArrayList<String>()
    let skip = ["if", "for", "while", "match", "return", "let", "mut", "Some", "None", "Ok",
        "Err", "new", "from", "as", "in", "loop", "else", "fn", "impl", "self"]
    var i: Int64 = 0
    while (i < body.size) {
        if (body[i] == 40) { // '('
            var e = i - 1
            while (e >= 0 && isIdentByteOf(body[e])) {
                e -= 1
            }
            let s = e + 1
            // 标识符前面是 `.` ⇒ 方法调用，不是 helper
            let afterDot = s > 0 && body[s - 1] == 46
            if (i > s && !afterDot) {
                var nb = ArrayList<Byte>()
                var k = s
                while (k < i) {
                    nb.add(body[k])
                    k += 1
                }
                if (nb.size > 0) {
                    let nm = String.fromUtf8(nb.toArray())
                    let first = body[s]
                    let isIdentStart = (first >= 97 && first <= 122) || (first >= 65 && first <= 90)
                    if (isIdentStart && !skip.contains(nm) && !out.contains(nm)) {
                        out.add(nm)
                    }
                }
            }
        }
        i += 1
    }
    return out
}

/** `fnName` 各实现体里的裸调用候选（宽松口径，只给追层用） */
public func helperCallNamesOfLoose(src: String, fnName: String): ArrayList<String> {
    let out = ArrayList<String>()
    if (fnName == "") {
        return out
    }
    for (im in fnImplsOf(src, fnName)) {
        for (nm in helperCallNamesInLoose(im.body)) {
            if (!out.contains(nm)) {
                out.add(nm)
            }
        }
    }
    return out
}

/** `fnName` 各实现体里的候选 helper（去重合并）。fnName 为空返回空集合——别让 `fn ` 裸匹配所有函数。 */
public func helperCallNamesOf(src: String, fnName: String): ArrayList<String> {
    let out = ArrayList<String>()
    if (fnName == "") {
        return out
    }
    for (im in fnImplsOf(src, fnName)) {
        for (nm in helperCallNamesIn(im.body)) {
            if (!out.contains(nm)) {
                out.add(nm)
            }
        }
    }
    return out
}

/**
 * 追层判据的候选：**路径限定 ∪ 裸调用**（0.39.162）。
 *
 * 为什么不能只用严格口径（`helperCallNamesIn`）：0.39.161 把 `save_article` / `load_article`
 * 改成裸调用 `resolve_app_data_dir_handle(&app)`，而严格口径只认 `foo::bar(`，候选直接为空 ⇒
 * 降级明明落在 `lib.rs` 的鸿蒙分支里，platform-api 仍判 fail（juCang 2026-11-29 实测）。
 *
 * 噪声靠两件事压：方法调用（`.foo(`）与关键字本来就被宽松口径排除；真正决定"算不算 helper"
 * 的是**工程里有没有同名 `fn` 定义**（取数层 `fillHelperSrcs` 只收真实定义）。
 * 路径限定那份排在前面——顺序即优先级，证据也按它先说。
 */
public func helperCallNamesAnyOf(src: String, fnName: String): ArrayList<String> {
    let out = helperCallNamesOf(src, fnName)
    for (nm in helperCallNamesOfLoose(src, fnName)) {
        if (!out.contains(nm)) {
            out.add(nm)
        }
    }
    return out
}

/**
 * 同 `judgePlatformSite`，但**允许沿命中函数体里的路径限定调用追一层 helper**（0.39.129）。
 *
 * 为什么：EcoPaste `app_data_dir` 的现场（2026-11-19）——命令层 `storage.rs` 调的是工程自己的
 * `core::paths::app_data_dir()`，鸿蒙回沙箱的逻辑在 helper 里，命令层自然没有 cfg 分支，
 * 旧判据只看命中文件 ⇒ "间接落地"被冤枉成 fail（§4-157 同族：观测缺陷当功能缺陷）。
 *
 * `helperSrcs`：helper 函数名 → 定义所在源文件全文（取数层负责填；工程内找不到的就不放进来）。
 * 追到的 helper 用同一套判据再判一次；**只追一层**，不递归。
 */
/** helper 追层深度：两层（0.39.131 起；再深容易把无关分支算成落地 = 假绿） */
public let HELPER_TRACE_DEPTH: Int64 = 2

/**
 * 沿调用链追 helper，看鸿蒙侧到底落没落地（最多 `maxDepth` 层，带防环）。
 *
 * 为什么要第二层（0.39.131，EcoPaste 现场实测）：命令层 `commands/storage.rs` 调工程自己的
 * `core::paths::app_data_dir()`，而 `app_data_dir` 本身是**平台中立**的——鸿蒙分支在它再下一层
 * 的 `bootstrap_dir()` 里（固定落 `/data/storage/el2/base/files`，11-19 真机白屏那轮的修法）。
 * 只追一层时 `app_data_dir` 因为"自己体内没有 cfg"被判成空壳 ⇒ platform-api 冤枉 fail
 * （§4-157 同族：观测缺陷当功能缺陷）。
 *
 * @return `""` = 链上没有落地的鸿蒙实现；否则给一句**说清链条**的证据（人能顺着复核）
 */
func helperChainLandedOf(src: String, fnName: String, helperSrcs: HashMap<String, String>,
    maxDepth: Int64, apiName: String): String {
    let seen = ArrayList<String>()
    return helperChainLandedFrom(src, fnName, helperSrcs, maxDepth, 0, seen, "", apiName)
}

/**
 * 这个 helper 跟被测的那处平台 API **有关系**吗（0.39.162）。
 *
 * 为什么必须问：`run()` 里既有 `tauri_plugin_opener::init()`（真缺口），又有裸调的
 * `resolve_app_data_dir(app)`（落地了）。放宽到裸调用之后，追层会把**不相干**的 helper 算成
 * 这处 API 的降级 ⇒ 假绿（juCang 实测：`tauri_plugin_opener` 被写成"有落地的鸿蒙分支"）。
 *
 * 判据只认两条之一：① helper **名字**里含 API 符号（`resolve_app_data_dir_handle` ⊃ `app_data_dir`）；
 * ② helper **自己的函数体**里出现这个符号（helper 换了名字但确实在包这处 API）。
 * 注意只能用函数体，**不能用整份文件**——同一个 `lib.rs` 里什么调用都有，用它判等于没判。
 *
 * `apiName` 为空（没有平台 API 上下文）时不过滤，保持旧口径；带空格的名字不是符号，一律算"判不了"⇒ 不算相关。
 */
public func helperApiRelatedOf(helperName: String, helperSrc: String, apiName: String): Bool {
    if (apiName == "") {
        return true
    }
    if (apiName.indexOf(" ").isSome()) {
        return false
    }
    if (helperName.indexOf(apiName).isSome()) {
        return true
    }
    for (im in fnImplsOf(helperSrc, helperName)) {
        if (platformApiUsedInBody(apiName, im.body)) {
            return true
        }
    }
    return false
}

func helperChainLandedFrom(src: String, fnName: String, helperSrcs: HashMap<String, String>,
    maxDepth: Int64, depth: Int64, seen: ArrayList<String>, chain: String,
    apiName: String): String {
    if (depth >= maxDepth) {
        return ""
    }
    // 第一层：路径限定 ∪ 裸调用（0.39.162 起；裸调用是 0.39.161 改写后的真实形态）。
    // 第二层起只用宽松口径——越深越要靠"工程内有同名 fn 定义"来兜底。
    var cand = helperCallNamesAnyOf(src, fnName)
    if (chain != "") {
        cand = helperCallNamesOfLoose(src, fnName)
    }
    for (h in cand) {
        if (h == fnName || seen.contains(h)) {
            continue
        }
        match (helperSrcs.get(h)) {
            case Some(hsrc) =>
                // 守卫有两条放行口（都不放过 juCang `run()` 那个假绿）：
                //  ① 第二跳起（`chain != ""`）：链已由第一跳锚定，再按 API 名筛会判死 EcoPaste
                //     的 `app_data_dir → bootstrap_dir`（后者体里是兄弟 API 名）；
                //  ② 命中函数**自己就叫这个名字**（`fnName` 含 API 符号，如 `paths.rs` 里的
                //     `app_data_dir` 本体）：它调的当然都是自己的落地路径（0.39.163 复跑实测：
                //     这一处曾被判"没有落地的鸿蒙实现"，而它的鸿蒙分支就在 `bootstrap_dir` 里）。
                //  `run()` 不满足②：函数名不含 `tauri_plugin_opener`，护栏照旧生效。
                let selfWrapper = apiName != "" && fnName.indexOf(apiName).isSome()
                if (chain == "" && !selfWrapper && !helperApiRelatedOf(h, hsrc, apiName)) {
                    continue
                }
                seen.add(h)
                var label = "${h}()"
                if (chain != "") {
                    label = "${chain} 又调的 ${h}()"
                }
                if (!ohosImplStubOnly(hsrc, h)) {
                    return "它调的 `${label}` 有落地的鸿蒙实现"
                }
                for (him in fnImplsOf(hsrc, h)) {
                    if (hasLandedOhosBlockIn(him.body)) {
                        return "它调的 `${label}` 体内的鸿蒙分支有落地的实现"
                    }
                }
                let deeper = helperChainLandedFrom(hsrc, h, helperSrcs, maxDepth, depth + 1,
                    seen, label, apiName)
                if (deeper != "") {
                    return deeper
                }
            case None => ()
        }
    }
    return ""
}

public func judgePlatformSiteWith(src: String, lineNo: Int64, helperSrcs: HashMap<String, String>): (Bool, String) {
    return judgePlatformSiteForApi(src, lineNo, helperSrcs, "")
}

/**
 * 同上，但带上**这处命中属于哪个平台 API**（0.39.162）。
 *
 * `apiName` 非空时，追层只认与它相关的 helper（名字或函数体里含该符号）——否则同一个函数里
 * "另一处 API 已落地"会把这一处洗白（juCang `run()`：`tauri_plugin_opener` 被 `app_data_dir`
 * 的 helper 顺带算成落地）。
 */
public func judgePlatformSiteForApi(src: String, lineNo: Int64, helperSrcs: HashMap<String, String>,
    apiName: String): (Bool, String) {
    let lines = src.split("\n", -1)
    // ⓿ 命中行是**声明**（`use` / `mod` / `extern crate`）就不是调用点——前端侧早有同款判据
    //    （`judgeFrontendSite` ⓿）。2026-12-03 EcoPaste 真机复验实测：`link.rs:4` 与 `storage.rs:11`
    //    都是 `#[cfg(not(target_env = "ohos"))] use tauri_plugin_opener::OpenerExt;`（已经门控排掉了），
    //    `tray/mod.rs:15` 是顶层 `use`，三条全因"找不到命中行所属函数"被判成缺口（§4-157 同族）。
    if (lineNo >= 1 && lineNo <= lines.size) {
        if (isRustDeclLineOf(lines[lineNo - 1].trimAscii())) {
            return (false, "命中行是 use/mod 声明，不是调用点（有没有落地看命令层与真机实测）")
        }
    }
    if (siteInFnSignatureOf(src, lineNo, apiName)) {
        return (false, "命中行在函数签名（参数/返回类型）里，不是调用点")
    }
    let fnName = enclosingFnOf(src, lineNo)
    if (fnName == "") {
        return (true, "找不到命中行所属函数，无法判定降级落没落地")
    }
    if (fnDesktopOnlyOf(src, lineNo)) {
        return (false, "用在 `${fnName}` 里，该函数桌面专用（`#[cfg(not(...ohos...))]`），鸿蒙上不编译这段")
    }
    if (siteInCfgExcludedBlockOf(src, lineNo)) {
        return (false, "用在 `${fnName}` 里，但命中行所在的 cfg 块把鸿蒙排除了，鸿蒙上不编译这段")
    }
    // 属性挂在**模块**上（`#[cfg(target_os = "macos")] mod macos { … }`）——函数自己头上没有，
    // 但整块在鸿蒙上不编译（EcoPaste apps_registry.rs:358 实测假 fail）。
    if (moduleGateExcludesOhosOf(src, lineNo)) {
        return (false, "用在 `${fnName}` 里，但该函数所在模块的 `#[cfg]` 把鸿蒙排除了，鸿蒙上不编译这段")
    }
    if (!ohosImplStubOnly(src, fnName)) {
        return (false, "用在 `${fnName}` 里，该函数有落地的鸿蒙实现")
    }
    // 一个函数、体内两块 cfg 的写法（habit-tree resolve_app_data_dir）：看函数体里的鸿蒙块
    for (im in fnImplsOf(src, fnName)) {
        if (hasLandedOhosBlockIn(im.body)) {
            return (false, "用在 `${fnName}` 里，该函数体内的鸿蒙分支有落地的实现")
        }
    }
    // 0.39.129 追一层；0.39.131 扩到两层（EcoPaste 现场：app_data_dir → bootstrap_dir）
    var tried = ArrayList<String>()
    for (h in helperCallNamesAnyOf(src, fnName)) {
        if (h != fnName && helperSrcs.contains(h)) {
            match (helperSrcs.get(h)) {
                case Some(hsrc) =>
                    if (helperApiRelatedOf(h, hsrc, apiName)) {
                        tried.add(h)
                    }
                case None => ()
            }
        }
    }
    let chain = helperChainLandedOf(src, fnName, helperSrcs, HELPER_TRACE_DEPTH, apiName)
    if (chain != "") {
        return (false, "用在 `${fnName}` 里，${chain}")
    }
    if (tried.size > 0) {
        var names = ""
        for (t in tried) {
            if (names != "") {
                names += "、"
            }
            names += t
        }
        return (true, "用在 `${fnName}` 里，该函数与它调的 helper（${names}）都没有落地的鸿蒙分支")
    }
    return (true, "用在 `${fnName}` 里，该函数没有落地的鸿蒙实现")
}

public func judgePlatformSite(src: String, lineNo: Int64): (Bool, String) {
    return judgePlatformSiteWith(src, lineNo, HashMap<String, String>())
}

/**
 * 一个命令的回调函数在鸿蒙侧**有没有落地实现**（两种形态都认）：
 * ① 整个函数被 `#[cfg(target_env = "ohos")]` 包裹；② 单函数体内再按 cfg 分块
 * （habit-tree `resolve_app_data_dir` / `open_url` 就是第 ② 种）。
 *
 * 只认 ① 会把"已经落了鸿蒙分支"的函数判成空壳（反过来只认 ② 同理），
 * 两种写法在真机上效果一样，判据必须都收。
 */
/**
 * 同 `commandImplLanded`，但允许沿函数体里的路径限定调用追一层 helper（0.39.129，判据同 judgePlatformSiteWith）。
 */
public func commandImplLandedWith(src: String, fnName: String, helperSrcs: HashMap<String, String>): Bool {
    return commandImplLandedForApi(src, fnName, helperSrcs, "")
}

/** 同 `commandImplLandedWith`，但带上这处命中属于哪个平台 API（0.39.162，判据同 judgePlatformSiteForApi） */
public func commandImplLandedForApi(src: String, fnName: String,
    helperSrcs: HashMap<String, String>, apiName: String): Bool {
    if (fnName == "") {
        return false
    }
    if (!ohosImplStubOnly(src, fnName)) {
        return true
    }
    for (im in fnImplsOf(src, fnName)) {
        if (hasLandedOhosBlockIn(im.body)) {
            return true
        }
    }
    return helperChainLandedOf(src, fnName, helperSrcs, HELPER_TRACE_DEPTH, apiName) != ""
}

public func commandImplLanded(src: String, fnName: String): Bool {
    return commandImplLandedWith(src, fnName, HashMap<String, String>())
}

// ============================================================
// 桥的双侧判据（0.39.114 / §4-162）：Rust 侧调了桥 ≠ 真机能用
// ============================================================
//
// 实测动机：把 `rfd::FileDialog` / `explorer` 这类原生 UI 换成桥之后，verify 判 pass、
// 交叉编译 exit=0，**真机点了没反应**——因为 `.ets` 里根本没有对应的 `cmd` 分支，
// 而 `cargo build`（含 `--target aarch64-unknown-linux-ohos`）**根本不编译 ArkTS**，
// 只有 `hvigor`（`lingqu-cli hap`）才会查。
//
// 所以"落地"的定义是**两侧都在**：Rust 分支里 `call_arkts("x")`，且 ArkTS 分发器里
// `case "x":` 存在。少任何半边都不算落地——只查 Rust 半边就是假绿（§4-116 同族）。

/** Rust 分支里往 ArkTS 走的那条调用的 cmd 名（不走桥就给空串） */
public func bridgeCmdInRustOf(body: String): String {
    for (m in ["call_arkts(\"", "callArkts(\""]) {
        let i = findFrom(body, m, 0)
        if (i >= 0) {
            let start = i + m.size
            let end = findFrom(body, "\"", start)
            if (end > start) {
                return body[start..end]
            }
        }
    }
    return ""
}

/**
 * ArkTS 分发器里有没有这个 cmd 分支。认现场的真实两种写法：
 *
 * - `switch` 形态：`case "pickFile":` / `case 'pickFile':`
 * - 协议字段形态（habit-tree / m3u8dl 实际就是这么写的）：`parsed.cmd === 'save_card'`
 *
 * 判据刻意收紧：命中的那处字符串**前 64 字符内必须出现 `cmd` 或 `case`**——
 * 否则注释里、别的协议字段里出现同名串就会被当成"实现了"（§4-65 那类假绿）。
 */
public func arktsDispatchHasCmdOf(etsSrc: String, cmd: String): Bool {
    if (cmd == "" || etsSrc == "") {
        return false
    }
    for (form in ["\"${cmd}\"", "'${cmd}'"]) {
        var from = 0
        while (true) {
            let i = findFrom(etsSrc, form, from)
            if (i < 0) {
                break
            }
            let back = if (i > 64) { i - 64 } else { 0 }
            let head = etsSrc[back..i]
            if (findFrom(head, "cmd", 0) >= 0 || findFrom(head, "case", 0) >= 0) {
                return true
            }
            from = i + form.size
        }
    }
    return false
}

/**
 * Rust 侧发出去的桥命令名（两种形态都要认，只认一种就会漏掉半个现场）：
 *
 * - 字面量形态：`call_arkts("open_url", ...)`
 * - 协议字段形态：`"cmd": "save_card"` / `cmd: "open_url"`（habit-tree 的 `ohos_bridge.rs`）
 */
public func rustBridgeCmdsOf(text: String): ArrayList<String> {
    let out = ArrayList<String>()
    if (text == "") {
        return out
    }
    // ① call_arkts("<cmd>"
    var from = 0
    while (true) {
        let i = findFrom(text, "call_arkts(\"", from)
        if (i < 0) {
            break
        }
        let start = i + "call_arkts(\"".size
        let e = findFrom(text, "\"", start)
        if (e <= start) {
            break
        }
        addCmdUnique(out, text[start..e])
        from = e + 1
    }
    // ② "cmd": "<cmd>" 与 cmd: "<cmd>"（冒号必须紧跟，否则会捞到别处的值）
    for (k in ["\"cmd\": ", "cmd: "]) {
        var f2 = 0
        while (true) {
            let i = findFrom(text, k, f2)
            if (i < 0) {
                break
            }
            var p = i + k.size
            while (p < text.size && (text[p] == 32 || text[p] == 9)) {
                p += 1
            }
            if (p < text.size) {
                let q = text[p]
                if (q == 34 || q == 39) {
                    let e = findFrom(text, if (q == 34) { "\"" } else { "'" }, p + 1)
                    if (e > p + 1) {
                        addCmdUnique(out, text[(p + 1)..e])
                        f2 = e + 1
                        continue
                    }
                }
            }
            f2 = i + k.size
        }
    }
    return out
}

/** 命令名只收 [a-z0-9_]（防把注释/句子当成 cmd） */
func isCmdNameOf(s: String): Bool {
    if (s.size == 0 || s.size > 40) {
        return false
    }
    for (i in 0..s.size) {
        let c = s[i]
        if ((c >= 97 && c <= 122) || (c >= 65 && c <= 90) || (c >= 48 && c <= 57) || c == 95) {
            continue
        }
        return false
    }
    return true
}

func addCmdUnique(out: ArrayList<String>, c: String): Unit {
    if (isCmdNameOf(c) && !out.contains(c)) {
        out.add(c)
    }
}

/**
 * 项目级双侧比对：Rust 发出去的 cmd 里，有哪些 ArkTS 分发器**没实现**。
 *
 * 这是"桥只写半边"的权威判据（§4-162）：空数组 = 两侧都在，非空 = 真机点了没反应的那几个。
 */
public func missingBridgeCmdsOf(rustText: String, etsSrc: String): ArrayList<String> {
    let out = ArrayList<String>()
    for (c in rustBridgeCmdsOf(rustText)) {
        if (!arktsDispatchHasCmdOf(etsSrc, c)) {
            out.add(c)
        }
    }
    return out
}

/** 一条命令的桥落地结论（两侧都有才算落地） */
public class BridgeVerdict {
    /** Rust 侧确实要往 ArkTS 走（否则这条命令与桥无关，判据不适用） */
    public var callsBridge: Bool = false
    /** 两侧都在 */
    public var landed: Bool = false
    /** 桥用的 cmd 名 */
    public var cmd: String = ""
    /** 结论一行（缺了哪一半要说清，否则界面只有"没落地"三个字） */
    public var reason: String = ""

    public init() {}
}

/**
 * 纯判定：这条命令的桥是不是**两侧都在**。
 *
 * 返回的 `callsBridge=false` 表示"不适用"（纯 Rust 逻辑，没有桥），调用方不该拿它扣分；
 * `callsBridge=true && landed=false` 才是要拦的那种——真机上点了不会有任何反应。
 */
public func bridgeTwoSidedOf(rustSrc: String, etsSrc: String, fnName: String): BridgeVerdict {
    let v = BridgeVerdict()
    if (fnName == "") {
        v.reason = "没有命令名，判不了"
        return v
    }
    var cmd = ""
    for (im in fnImplsOf(rustSrc, fnName)) {
        let c = bridgeCmdInRustOf(im.body)
        if (c != "") {
            cmd = c
            break
        }
    }
    if (cmd == "") {
        v.reason = "这个命令不经过 ArkTS 桥"
        return v
    }
    v.callsBridge = true
    v.cmd = cmd
    if (etsSrc == "") {
        v.reason = "Rust 侧调了 call_arkts(\"${cmd}\")，但工程里找不到 ArkTS 分发器（没有含 __ohos_dispatch 的 .ets）"
        return v
    }
    if (!arktsDispatchHasCmdOf(etsSrc, cmd)) {
        v.reason = "Rust 侧调了 call_arkts(\"${cmd}\")，但 ArkTS 分发器里没有 case \"${cmd}\" 分支——" +
            "真机点了不会有反应（cargo 不审 ArkTS，只有 hvigor 会审）"
        return v
    }
    v.landed = true
    v.reason = "两侧都在：Rust call_arkts(\"${cmd}\") + ArkTS case \"${cmd}\""
    return v
}

/** 落档里的命中位置（`src-tauri/src/commands.rs:157`）→ 行号（取不到给 0） */
public func siteLineOf(site: String): Int64 {
    var cut: Int64 = -1
    var i = 0
    while (i < site.size) {
        if (site[i] == 58 && i + 1 < site.size && site[i + 1] >= 48 && site[i + 1] <= 57) {
            cut = i
        }
        i += 1
    }
    if (cut < 0) {
        return 0
    }
    var v: Int64 = 0
    var j = cut + 1
    while (j < site.size) {
        let c = site[j]
        if (c < 48 || c > 57) {
            break
        }
        v = v * 10 + Int64(c) - 48
        j += 1
    }
    return v
}

/**
 * 前端（`.ts` / `.js` / `.html`）里一处平台 API 调用**算不算缺口**。返回 (是缺口, 为什么)。
 *
 * 前端没有 `#[cfg(target_env = "ohos")]` 可判，落地的形态是**兜底路径**：
 * ```
 * async function fillVersion() {
 *   let v = APP_VERSION_FALLBACK;      // 兜底值
 *   try { v = await getVersion(); }    // 平台有就取真的
 *   catch { /* 没有就留兜底 */ }
 * }
 * ```
 * 判据只有一条：命中点所在函数块里有 `catch` → 失败有去处，算落地；没有 → 缺口。
 * 纯函数（不碰文件系统），便于单测。
 */
public func judgeFrontendSite(src: String, lineNo: Int64): (Bool, String) {
    let lines = src.split("\n", -1)
    // ⓿ 命中行如果是 `import` / `export … from`，那**根本不是调用点**——
    //    2026-11-19 EcoPaste 实测：`App.tsx:1` 与 `useAppTheme.ts:2` 都是
    //    `import { getCurrentWebviewWindow } from "@tauri-apps/api/webviewWindow"`，
    //    却被当成"平台 API 调用"判缺口（§4-157 同族：观测缺陷当功能缺陷）。
    if (lineNo - 1 < lines.size) {
        let hit = lines[lineNo - 1].trimAscii()
        if (hit.startsWith("import ") || (hit.startsWith("export ") && hit.contains(" from "))) {
            return (false, "命中行是 import 语句，不是调用点，不计缺口")
        }
    }
    // ① 命中行的字节偏移（用来界定"往上找函数"的范围）
    var off: Int64 = 0
    var k: Int64 = 0
    while (k < lineNo - 1 && k < lines.size) {
        off = off + lines[k].size + 1
        k += 1
    }
    // ② 最近的函数起点：`function ` 与**箭头函数**（`const f = async () => {`）都要认。
    //    只认 `function ` 会把 EcoPaste 的 `const initializeAppMetadata = async () => {`
    //    判成"找不到所属函数"，而它里面明明有 try/catch 兜底。
    var start: Int64 = -1
    var idx: Int64 = 0
    while (idx < lineNo - 1 && idx < lines.size) {
        let t = lines[idx].trimAscii()
        if (t.contains("function ") || (t.contains("=>") && (t.endsWith("{") || t.endsWith("=> {")))) {
            start = idx
        }
        idx += 1
    }
    if (start < 0) {
        return (true, "找不到命中点所属函数（无法判定有没有兜底）")
    }
    // ③ 从函数起点往后 60 行内看有没有 catch：前端落地的形态就是 try/catch 兜底
    var body = ""
    var m = start
    while (m < lines.size && m < start + 60) {
        body += lines[m] + "\n"
        m += 1
    }
    if (body.contains("catch")) {
        return (false, "调用点所在函数有 try/catch 兜底，平台不支持时走回落（前端降级已落地）")
    }
    return (true, "调用点所在函数没有 try/catch 兜底，平台不支持时直接抛错/静默失败")
}

/** 可用率统计（口径见文件头） */
public class VerifyStats {
    public var total: Int64 = 0        // 清单总条数
    public var pass: Int64 = 0
    public var fail: Int64 = 0
    public var limit: Int64 = 0        // 平台限制（不计入分母）
    public var unknown: Int64 = 0      // 没证据（计入分母、不算通过）
    /** 有结论的项数（pass + fail）——**这才是 A4 的分母** */
    public var covered: Int64 = 0
    /** 未测项数（unknown）：**不进分母**，但必须在报告与界面里显式写出来 */
    public var notVerified: Int64 = 0
    /**
     * **移植验收项**里的通过条数（`category == "transplant"` 且 verdict=pass）。
     *
     * 为什么不复用 `pass`：`pass` 含 launch/build/hap/frontend 这些装配项，而 `covered` 只数移植项。
     * 两者相除就是用户实测看到的「可用率 0%（**4/3 项有结论**）」——分子比分母还大（0.39.93）。
     */
    public var featurePass: Int64 = 0
    /**
     * 移植验收项总数（D-020：**A4 的分母只认这一类**）。
     *
     * 业务功能（`category == "business"`，即 `feat:<IPC 命令>`）**不进这个数**——
     * 逐条点永远点不完，缺网/缺配置也必然过不了，那不属移植职责。
     */
    public var transplantTotal: Int64 = 0
    /** 移植项里没证据的条数（不进分母，但必须在报告与界面里写出来） */
    public var transplantNotVerified: Int64 = 0
    /** 业务功能条数（只统计"扫到多少"，**不要求逐条有结论**） */
    public var businessTotal: Int64 = 0
    /** 业务功能里真机冒烟点过的条数（单列，不计分） */
    public var businessTested: Int64 = 0
    /** 业务冒烟里通过的条数（同样不计分，只作参考） */
    public var businessPass: Int64 = 0
    /** 移植项里**来自真机实测**的条数（口径说明要能说清来源） */
    public var probeFeatures: Int64 = 0
    /** 分母的口径来源：`transplant`（移植验收项）/ `gates-only`（没扫过，只能退回装配口径） */
    public var scope: String = ""
    /** 口径来源的人话解释（直接进报告，别让人猜这个百分比在算谁） */
    public var scopeNote: String = ""
    /** 可用率 = transplantPass / transplantCovered；分母为 0 时按 0 处理（绝不"没数据就给 100"） */
    public var ratePercent: Int64 = 0

    public func toJson(): JsonObject {
        var o = JsonObject()
        o.put("total", JsonInt(this.total))
        o.put("pass", JsonInt(this.pass))
        o.put("fail", JsonInt(this.fail))
        o.put("limit", JsonInt(this.limit))
        o.put("unknown", JsonInt(this.unknown))
        o.put("covered", JsonInt(this.covered))
        o.put("notVerified", JsonInt(this.notVerified))
        o.put("featurePass", JsonInt(this.featurePass))
        o.put("transplantTotal", JsonInt(this.transplantTotal))
        o.put("transplantNotVerified", JsonInt(this.transplantNotVerified))
        o.put("businessTotal", JsonInt(this.businessTotal))
        o.put("businessTested", JsonInt(this.businessTested))
        o.put("businessPass", JsonInt(this.businessPass))
        o.put("probeFeatures", JsonInt(this.probeFeatures))
        o.put("scope", JsonString(this.scope))
        o.put("scopeNote", JsonString(this.scopeNote))
        o.put("ratePercent", JsonInt(this.ratePercent))
        return o
    }
}

/**
 * 纯函数：设备离线时，这一项的判定该落成什么（0.39.154）。
 *
 * 两条规则，都指向"没跑 ≠ 跑了没过"（§4-63）：
 *   ① 本次判出来的 `pass` 保留（设备离线也测得出的事实，如编译/装配）；
 *   ② 上次落档是 `pass` 的，**沿用**——那是真机实测过的证据，不该因为今天手机没连上就消失；
 *   ③ 本次 `fail` 降成 `unknown`：没有设备时"装不上"根本判不了，写 fail 是把观测缺陷当功能缺陷。
 *
 * [newVerdict] 本次算出来的，[priorVerdict] 上次落档里的（没有就给空串）。
 */
public func verdictUnderDeviceOfflineOf(newVerdict: String, priorVerdict: String): String {
    if (newVerdict == "pass") {
        return "pass"
    }
    if (priorVerdict == "pass") {
        return "pass"
    }
    if (newVerdict == "fail") {
        return "unknown"
    }
    return newVerdict
}

/**
 * 纯函数：设备离线时哪些条目**依赖真机**（只有它们做上面的合并）。
 *
 * `build` / `hap` / `platform-api` 这些在设备离线时照样能判——把它们也降级就是把
 * 已经确凿的结论一起丢掉（另一种瞒报）。
 */
public func deviceDependentCheckIds(): Array<String> {
    return ["launch", "frontend", "events"]
}

/**
 * 0.39.224：窗口没有 `url` 时 launch 项的话术（纯函数，便于单测钉住）。
 *
 * 现场（2026-12-12 界面全流程）：`pageLoaded=true`、截图也采到了、`deploy.verdict.ok=true`，
 * 真机屏幕却是纯白——`windowUrlGap` 早写着「窗口 "main" 没有 url」。旧口径这一项直接 `pass`，
 * 于是「可用率 83%」与「真机纯白」并存。按 §4-63 记 `unknown`（不进分母，但报告里点名）。
 */
public func launchRenderUnprovenNoteOf(windowUrlGap: String): String {
    if (windowUrlGap.size == 0) {
        return ""
    }
    return "渲染**未证实**（${windowUrlGap}）：页面已加载但窗口没有 url，屏幕可能纯白——" +
        "照同一框架的成功移植仓补 url（首窗要登录态用 \"/login\" 这类根路由）后 build 重编 .so，再复验"
}

/**
 * B2（0.39.241）：真机屏幕是应用自己的错误页（ArkWeb 控制台有 JS 报错）时 launch/frontend 的话术。
 *
 * 现场（2026-12-24 note-gen 实测）：`pageLoaded=true`、`hilogHealthy=true`，真机截图却是
 * 应用自己的错误恢复页（`Cannot read properties of null (reading 'getItem')`）；旧口径只按
 * 「窗口没有 url」记 `unknown`（渲染未证实），没有把 hilog 的 `ARKWEB-CONSOLE` 报错当判据。
 * 现在有 console 报错就是**已判定的失败**（不是未证实）：判 fail 并给出根因提示。
 */
public func launchConsoleErrorNoteOf(count: Int64, first: String): String {
    var s = "页面有 JS 报错（应用自己的错误页，ArkWeb 控制台 ${count} 条）"
    if (first.size > 0) {
        s += "：${first}"
    }
    let hint = consoleErrorHintOf(first)
    if (hint.size > 0) {
        s += " —— ${hint}"
    }
    return s
}

/**
 * 从输入生成功能清单。
 *
 * 清单是**推导**出来的，不是手写死的：命令/事件/插件/前端/平台 API 的条数决定有没有这一项，
 * 部署与日志决定它的判定。这样换一个样本工程，清单自动跟着变（T6-1 的要求）。
 */
public func buildChecklist(inp: ChecklistInput): ArrayList<CheckItem> {
    let items = ArrayList<CheckItem>()

    // ① 启动与首屏（真机侧最基础的一条：装得上、起得来、日志没崩）
    // 0.39.180（HuLa 实机白屏但 verify 判 pass）：这条**只证明"装上了、进程起来过、没崩栈"**，
    // 不证明"界面真的渲染出来"——白屏/起来即退在这一口径下是看不见的（§4-200 同族）。
    // 判据口径写进标题与 note，别让读者把 pass 读成"界面正常"。
    let launch = CheckItem("launch", "应用装得上、起得来（不代表界面已渲染）")
    if (inp.installed) {
        launch.evidence.add("hdc install：install bundle successfully")
    }
    if (inp.started) {
        launch.evidence.add("aa start：start ability successfully")
    }
    if (inp.screenshotCount > 0) {
        launch.evidence.add("真机截图 ${inp.screenshotCount} 张（.lingqu/evidence/）")
    }
    if (inp.crashCount > 0) {
        launch.evidence.add("faultlog 崩溃记录 ${inp.crashCount} 条")
    }
    if (inp.deviceOffline) {
        // 0.39.154：设备不在线 ≠ 没装上。以前这里落进 `!installed` 分支判 fail，把上次真机证据也盖掉
        launch.verdict = "unknown"
        launch.note = "设备不在线：本次未复测（**不是失败**；连上设备后重跑 verify）"
    } else if (!inp.installed) {
        launch.verdict = "fail"
        launch.note = "没装上（先跑 ⑥ 屏「安装并启动」；签名问题看 ⑤ 屏「签名体检」）"
    } else if (!inp.started) {
        launch.verdict = "fail"
        launch.note = "装上了但没起来（多半 ability/bundle 名不对）"
    } else if (!inp.hilogHealthy || inp.crashCount > 0) {
        launch.verdict = "fail"
        launch.note = "hilog 有崩溃痕迹或 faultlog 有记录"
    } else if (inp.pageLoadedKnown && !inp.pageLoaded) {
        // 0.39.181：hilog 里没有 OnPageEnd 200 ⇒ 页面没加载完，白屏/起来即退不能算通过
        launch.verdict = "unknown"
        launch.note = "没捕到 `OnPageEnd httpStatusCode:200`：页面**没有加载完成**（白屏/起来即退都属于这一类），" +
            "不能判通过；先看 hilog 的 `Name mismatch` / `onProcessDied`（见任务书白屏三条判据）"
    } else if (inp.consoleErrorCount > 0) {
        // B2（0.39.241）：真机屏幕是应用自己的错误页（ArkWeb 控制台有 JS 报错）⇒ 已判定失败，
        // 不再是「渲染未证实」的 unknown（2026-12-24 note-gen 实测）。
        launch.verdict = "fail"
        launch.note = launchConsoleErrorNoteOf(inp.consoleErrorCount, inp.consoleErrorFirst)
        launch.evidence.add("ArkWeb 控制台 JS 报错 ${inp.consoleErrorCount} 条（hilog ARKWEB-CONSOLE）")
    } else if (inp.screenshotCount == 0) {
        launch.verdict = "unknown"
        launch.note = "缺截图证据（点「采集证据」）"
    } else if (inp.windowUrlGap.size > 0) {
        // 0.39.224：页面加载了、截图也采到了，但窗口没有 url ⇒ 屏幕可能纯白 ⇒ **渲染未证实**。
        // 旧口径这里直接 pass，于是「可用率 83%」能和「真机纯白」并存（2026-12-12 界面全流程实测）。
        // 按 §4-63：没测到 ≠ 通过，记 unknown（不进可用率分母，但报告里点名）。
        launch.verdict = "unknown"
        launch.note = launchRenderUnprovenNoteOf(inp.windowUrlGap)
    } else {
        launch.verdict = "pass"
        // 0.39.180：把口径说死——白屏/起来即退不会被这条发现，别拿 pass 当"界面正常"。
        launch.note = "进程起来过且无崩栈；**截图为空白页也算通过**——要判界面是否真渲染，" +
            "看 hilog 的 `OnPageEnd httpStatusCode:200` 或 `uitest dumpLayout` 里的 rootWebArea"
    }
    items.add(launch)

    // ② 交叉编译（.so 能编出来且前端指纹对得上）——没有这条，后面全是空中楼阁
    let build = CheckItem("build", "交叉编译通过，前端指纹一致")
    if (inp.buildOk) {
        build.evidence.add("t2h:build：cargo build --target aarch64-unknown-linux-ohos exit=0")
    }
    if (inp.assetOk) {
        build.evidence.add(".so 内嵌 AssetKey ↔ dist/ 双向比对一致")
    }
    if (!inp.hasBuild) {
        build.verdict = "unknown"
        build.note = "没跑过交叉编译（⑤ 屏「交叉编译（OHOS）」）"
    } else if (!inp.buildOk) {
        build.verdict = "fail"
        build.note = "交叉编译跑过但没通过（看 .lingqu/build/<工程>.json 的 exitCode / firstError）"
    } else if (!inp.assetOk) {
        build.verdict = "fail"
        build.note = "前端指纹不一致：改了前端没重编 .so（会白屏）"
    } else {
        build.verdict = "pass"
    }
    items.add(build)

    // ③ HAP 装配（含"应用自己的 .so 进包"这条点名校验）
    let hap = CheckItem("hap", "HAP 装配通过（应用 .so 已进包、无死资源）")
    if (inp.hapOk) {
        hap.evidence.add("t2h:hap：gates.passed=true")
    }
    if (inp.hapBuilt) {
        hap.evidence.add("hvigor assembleHap 成功（built=true）")
    }
    if (inp.hapSigned) {
        hap.evidence.add("产物是 signed HAP（signed=true）")
    }
    if (!inp.hasHap) {
        hap.verdict = "unknown"
        hap.note = "没跑过装配（⑤ 屏「装配 HAP」）"
    } else if (!inp.hapBuilt) {
        hap.verdict = "fail"
        hap.note = "装配跑过但 hvigor 没成功（看 .lingqu/hap/<工程>.log）"
    } else if (!inp.hapOk) {
        // 跑过、包也出来了，是**闸**没过（最典型：rawfile/ 里有死资源）——
        // 这是"跑了没过"，必须报 fail 并把第一条失败贴出来，不能混成"没跑过"
        hap.verdict = "fail"
        hap.note = if (inp.hapFirstFailure != "") {
            "装配闸未通过：${inp.hapFirstFailure}"
        } else {
            "装配闸未通过（看 .lingqu/hap/<工程>.json 的 gates.failures）"
        }
    } else {
        hap.verdict = "pass"
    }
    items.add(hap)

    // ④ 原应用业务功能逐条（D-020：**不进 A4 分母**，只统计条数 + 供真机冒烟）
    //   判定顺序固定：人测过 → 以人的结论为准；命中平台 API 且降级未落地 → fail（说明这个平台能力没接上）；
    //   其余 → 未测（不是"不可用"，是"没人验过"）
    for (f in inp.features) {
        let title = if (f.title != "") { f.title } else { f.commandName }
        let it = CheckItem("feat:${f.commandName}", title)
        it.kind = "feature"
        // D-020：扫描出来的 IPC 命令是**原应用自己的业务功能**，不进移植验收分母、也不判 fail；
        // `probe:` 前缀的是真机冒烟点按，单独归 smoke（同样不计入通过率）
        it.category = if (f.commandName.startsWith("probe:")) { "smoke" } else { "business" }
        if (f.degradedApi != "") {
            it.evidence.add("命中平台 API：${f.degradedApi}")
        }
        if (f.bridgeCmd != "") {
            it.evidence.add("ArkTS 桥 cmd：${f.bridgeCmd}")
        }
        if (f.bridgeMissing != "") {
            it.evidence.add(f.bridgeMissing)
        }
        if (f.fallbackLanded) {
            it.evidence.add("鸿蒙侧有落地的替代实现（不是空壳分支）")
        } else if (f.degradedApi != "") {
            it.evidence.add("鸿蒙侧分支是空壳（只 return None / todo!()）→ 前端拿到 null 静默不做任何事")
        }
        if (f.probeVerdict != "") {
            // 真机点过 → 以实测为准（证据强度高于任何静态推断）
            it.verdict = f.probeVerdict
            let seen = if (f.probeNote != "") { f.probeNote } else { "真机上点按过" }
            it.note = "真机实测：${seen}"
            for (e in f.probeEvidence) {
                it.evidence.add("实测证据：${e}")
            }
        } else if (f.humanVerdict == "fail") {
            it.verdict = "fail"
            it.note = "人工实测：真机上这项不可用"
        } else if (f.humanVerdict == "pass") {
            it.verdict = "pass"
            it.note = "人工实测：真机上可用"
        } else if (f.degradedApi != "" && !f.fallbackLanded) {
            // D-020：平台 API 空壳是**移植项**（platform-api）该记的账，那里已经判 fail 了；
            // 业务功能本身没人实测过 → 只能记未测。否则同一件事扣两次，还会让业务清单
            // 出现一片红色 fail，看着像"原应用全崩"——那是误报，不是移植结论。
            it.verdict = "unknown"
            it.note = "未实测；它依赖的「${f.degradedApi}」在鸿蒙侧是空壳（这条已由移植项 platform-api 记 fail），" +
                "业务功能本身不计分"
        } else {
            it.verdict = "unknown"
            it.note = "未测：需要真机交互证据（点了真的出结果）或人工确认；不进可用率分母，但计入未测项"
        }
        items.add(it)
    }

    // ⑤ 聚合的 IPC 项：只在**没有功能明细**（没扫过）时保留。
    //   判据只剩"应用起来了"，一条命令都没调过 → 只能是 unknown（旧版判 pass，正是分母虚高的源头）。
    if (inp.features.size == 0 && inp.commandCount > 0) {
        let cmd = CheckItem("ipc", "IPC 命令通道可用（共 ${inp.commandCount} 条命令）")
        if (inp.started) {
            cmd.evidence.add("aa start 成功；后端已加载能力清单")
        }
        if (inp.blockerCount > 0) {
            cmd.evidence.add("扫描发现 ${inp.blockerCount} 个阻塞项（见 ② 迁移画像）")
        }
        cmd.verdict = "unknown"
        cmd.note = "只有「应用起来了」这条间接证据，一条命令都没真调过 → 未测（旧版据此判通过，可用率才虚高）"
        items.add(cmd)
    }

    // ⑤ 事件回投（后端 → 前端）：条数来自扫描
    if (inp.eventCount > 0) {
        let ev = CheckItem("events", "后端事件回投可用（共 ${inp.eventCount} 个事件）")
        if (inp.eventProbePass > 0) {
            // 真机逐条触发过（probe.json 的 `event:<名称>`）→ 有事实证据才判 pass
            ev.verdict = "pass"
            ev.note = "真机实测：${inp.eventProbePass} 个事件逐条触发过，且看到回投生效"
            for (n in inp.eventProbeNames) {
                ev.evidence.add("实测触发：${n}")
            }
        } else {
            ev.verdict = "unknown"
            ev.note = "事件通路要逐条触发才算验证；当前只有「应用起来了」这条间接证据" +
                "（补法：`lingqu-cli probe --path . --event <事件名> --click-file <按钮文本文件> --expect-log-file <期望日志行文件>`；" +
                "点不出来的事件改用非点击触发 `--trigger restart|launch|deeplink|shell|observe`（deeplink 配 `--uri-file`、shell 配 `--cmd-file`）；" +
                "它会把 `event:<事件名>` 写进 `<工程>.probe.json`，下次 verify 直接判 pass）"
            if (inp.started) {
                ev.evidence.add("应用已启动（间接证据，未逐条触发）")
            }
        }
        items.add(ev)
    }

    // ⑥ 插件能力：桌面特有插件在鸿蒙上是平台限制，不该算失败
    if (inp.pluginCount > 0) {
        let plug = CheckItem("plugins", "插件能力（共 ${inp.pluginCount} 个，桌面专有的记为平台限制）")
        plug.evidence.add("逐条判定见 ③ 依赖扫描与 ② 迁移画像")
        plug.verdict = if (inp.started) { "pass" } else { "unknown" }
        items.add(plug)
    }

    // ⑦ 前端资源加载（前端文件数来自扫描；命中前端指纹闸才算过）
    if (inp.frontendCount > 0) {
        let fe = CheckItem("frontend", "前端资源打进 .so 并正确加载（${inp.frontendCount} 个源文件）")
        if (inp.assetOk) {
            fe.evidence.add("AssetKey 双向比对一致")
        }
        if (inp.screenshotCount > 0) {
            // 0.39.225：截图只能证明"采到了证据"，不能证明"界面可见"——白页的截图照样采得到。
            fe.evidence.add("真机截图 ${inp.screenshotCount} 张（截图存在 ≠ 界面可见）")
        }
        // 0.39.225：**截图存在 ≠ 界面可见**（§4-63）。窗口缺 `url` ⇒ 渲染未证实：
        // 2026-12-13 屏幕级复验里真机内容区近白 100%，本项仍凭 `screenshotCount > 0` 判 `pass`
        // 并写「真机截图可见界面」——与 `launch` 旧口径（「截图为空白页也算通过」）同一族假绿。
        if (inp.consoleErrorCount > 0) {
            // B2（0.39.241）：真机屏幕是应用自己的错误页（ArkWeb 控制台有 JS 报错）⇒ fail
            fe.verdict = "fail"
            fe.note = launchConsoleErrorNoteOf(inp.consoleErrorCount, inp.consoleErrorFirst)
            fe.evidence.add("ArkWeb 控制台 JS 报错 ${inp.consoleErrorCount} 条")
        } else if (inp.windowUrlGap.size > 0) {
            fe.verdict = "unknown"
            fe.note = "前端资源进包了，但**渲染未证实**（${inp.windowUrlGap}）：截图采到了不等于界面可见——" +
                "照同一框架的成功移植仓补 url（首窗要登录态用 \"/login\" 这类根路由）后 build 重编 .so，再复验"
        } else {
            fe.verdict = if (inp.assetOk && inp.screenshotCount > 0) { "pass" } else { "unknown" }
            if (fe.verdict == "unknown") {
                fe.note = "缺截图或指纹证据"
            }
        }
        items.add(fe)
    }

    // ⑧ 平台限制登记（0.39.178 分两档，D-020）：
    //   ① **已知平台缺口**（鸿蒙压根没这能力，如 OHOS 无 ALSA 的录音/放音）⇒ 记 `limit` 并写明原因，
    //      剔出可用率分母——它不是移植缺陷，不该按 fail 扣分（用户实测点破：上次迁移就栽在音频族）；
    //   ② **降级未落地**（我们有降级设计但代码是空壳）⇒ 仍判 `fail` 并点名，
    //      不许拿「平台限制」把没做的事藏起来（§4-191）。
    if (inp.platformCount > 0 || inp.platformItems.size > 0) {
        let n = if (inp.platformItems.size > 0) { inp.platformItems.size } else { inp.platformCount }
        let lim = CheckItem("platform-api", "平台限制（${n} 处）是否都有落地的降级方案")
        var unlanded = ArrayList<String>()
        var gapNames = ArrayList<String>()
        var gapReasons = ArrayList<String>()
        for (p in inp.platformItems) {
            if (p.fallbackLanded) {
                continue
            }
            let why = platformLimitReasonOf(p.name)
            if (why.size > 0) {
                gapNames.add(p.name)
                if (!gapReasons.contains(why)) {
                    gapReasons.add(why)
                }
            } else {
                unlanded.add(p.name)
            }
        }
        if (inp.platformItems.size == 0) {
            lim.verdict = "unknown"
            lim.note = "登记了 ${inp.platformCount} 处平台 API，但没有「降级方案是否落地」的证据 → 不能算平台限制"
        } else if (unlanded.size > 0) {
            lim.verdict = "fail"
            lim.note = "${unlanded.size} 处没有落地的降级方案：${joinNames(unlanded)}" +
                "（对应功能在真机上不可用，不许剔出分母）"
        } else if (gapNames.size > 0) {
            lim.verdict = "limit"
            lim.note = "平台能力缺口 ${gapNames.size} 处（无法在鸿蒙实现，非移植缺陷）：" +
                joinNames(gapNames) + " —— " + joinReasons(gapReasons) + "；已按 D-020 剔出可用率分母"
            lim.evidence.add("平台缺口判据：platformLimitReasonOf() 只收「平台没有等价物」的能力名")
        } else {
            // 0.39.216：**全部落地**不是"平台限制"，是"降级做成了"。
            // 旧写法判 `limit`（并剔出分母），报告据此渲染出一条「N 项移植验收项受平台限制」的中风险——
            // rust-music-3 真机复验时看到的就是这条：note 明明写「每一处都有落地的降级方案」，
            // 风险面板却说它"受平台限制"（§4-63 第三态：*跑了、也落地了，但结论被写成没做成*）。
            // `limit` 只该留给「平台根本没有等价物」（上面的 gapNames 分支，D-020）。
            lim.verdict = "pass"
            lim.note = "每一处都有落地的降级方案（无损降级）→ 计入可用率分母"
        }
        lim.evidence.add("扫描口径：platform_apis=${inp.platformCount}")
        for (p in inp.platformItems) {
            if (p.note != "") {
                lim.evidence.add("${p.name}：${p.note}")
            }
        }
        items.add(lim)
    }

    // ⑨ 真机点按冒烟（0.39.159）：`probe --auto` 按**按钮文本**记的结论单列成行。
    //    以前这些条目躺在 `.probe.json` 里没人读 ⇒ 界面上永远"实测 0 条"（§4-135 同族）。
    //    口径不变：`category=smoke`，**不进 A4 分母**（D-020）。
    for (sp in inp.smokeProbes) {
        if (sp.text == "") {
            continue
        }
        let sm = CheckItem("feat:probe:${sp.text}", "${sp.text}（真机点按）")
        sm.kind = "feature"
        sm.category = "smoke"
        sm.verdict = if (sp.verdict == "pass" || sp.verdict == "fail" || sp.verdict == "limit") {
            sp.verdict
        } else {
            // probe 里记 unknown 的（例如"点了没反应，可能是没点中"）就保持 unknown，不升也不降
            "unknown"
        }
        sm.note = if (sp.note != "") { sp.note } else { "真机点按（结论见 .probe.json）" }
        sm.evidence.add("来源：.lingqu/verify/<工程>.probe.json（probe --auto）")
        items.add(sm)
    }

    return items
}

/** 把名字拼成一行人话（`a、b、c`），报告里点名用 */
func joinNames(names: ArrayList<String>): String {
    var s = ""
    for (x in names) {
        if (s != "") {
            s += "、"
        }
        s += x
    }
    return s
}

/** 平台缺口原因并列（`；` 分隔）——原因往往是一整句，用顿号会读不清 */
func joinReasons(reasons: ArrayList<String>): String {
    var s = ""
    for (x in reasons) {
        if (s != "") {
            s += "；"
        }
        s += x
    }
    return s
}

/**
 * 按口径统计通过率（见文件头 ①②，D-020）。
 *
 * **分母只认移植验收项**（`category=transplant`）：装得上/起得来/渲染/前端资源/通道/平台能力。
 * 原应用的业务功能（`business`）与真机冒烟（`smoke`）**单独计数、不进分母**——逐条点永远点不完。
 * 一条移植项都没有（没跑过 verify）时退回装配口径，并在 `scope / scopeNote` 里写明
 * "这不代表功能可用"——让人一眼看出这个百分比在算谁。
 */
public func computeStats(items: ArrayList<CheckItem>): VerifyStats {
    let s = VerifyStats()
    // 全局计数（total/pass/fail/limit/unknown）**只覆盖移植项**：界面顶栏拿它显示
    // 「通过 5/6」「失败 2」，若把冒烟项也算进来，一条业务功能点不亮就会被读成移植失败。
    // 业务功能与冒烟各自单独计数（businessTotal/…/probeFeatures），见下面的分支。
    // 口径（D-020）：**分母只认 `category=transplant`**——移植该负责的事。
    // 业务功能（`feat:<IPC 命令>`）与真机冒烟单独计数：逐条点永远点不完，缺网/缺配置也必然过不了，
    // 那不属移植职责，塞进分母就是替原应用的 bug 背锅（§4-63 第三态）。
    var tTotal: Int64 = 0
    var tPass: Int64 = 0
    var tCovered: Int64 = 0
    var tNotVerified: Int64 = 0
    var bTotal: Int64 = 0
    var bTested: Int64 = 0
    var bPass: Int64 = 0
    var sSmoke: Int64 = 0
    for (it in items) {
        if (it.category == "business") {
            bTotal += 1
            if (it.verdict == "pass") {
                bTested += 1
                bPass += 1
            } else if (it.verdict == "fail") {
                bTested += 1
            }
            continue
        }
        if (it.category == "smoke") {
            sSmoke += 1
            if (it.verdict == "pass") {
                bTested += 1
                bPass += 1
            } else if (it.verdict == "fail") {
                bTested += 1
            }
            continue
        }
        // transplant：平台限制项照旧不进分母（但计入 total 与 limit，让人看得见"有限制"）
        s.total += 1
        if (it.verdict == "pass") {
            s.pass += 1
        } else if (it.verdict == "fail") {
            s.fail += 1
        } else if (it.verdict == "limit") {
            s.limit += 1
        } else {
            s.unknown += 1
        }
        if (it.verdict == "limit") {
            continue
        }
        tTotal += 1
        if (it.verdict == "pass") {
            tPass += 1
            tCovered += 1
        } else if (it.verdict == "fail") {
            tCovered += 1
        } else if (it.verdict == "unknown") {
            tNotVerified += 1
        }
    }
    s.transplantTotal = tTotal
    s.transplantNotVerified = tNotVerified
    s.businessTotal = bTotal
    s.businessTested = bTested
    s.businessPass = bPass
    s.probeFeatures = sSmoke
    if (tTotal > 0) {
        s.scope = "transplant"
        let unmeasured = if (tNotVerified > 0) { "；另有 ${tNotVerified} 项未测" } else { "" }
        s.scopeNote = "分母 = 移植验收项 ${tTotal} 条（装得上/起得来/渲染得出/前端资源进包/IPC 与事件通道/" +
            "平台能力有落地等价物），通过 ${tPass} / 有结论 ${tCovered}${unmeasured}" +
            "。业务功能 ${bTotal} 条只作冒烟记录（实测 ${bTested} 条，通过 ${bPass} 条），属原应用职责，不计入移植验收"
        s.covered = tCovered
        s.notVerified = tNotVerified
        s.featurePass = tPass
        if (tCovered > 0) {
            s.ratePercent = (tPass * 100) / tCovered
        }
    } else {
        s.scope = "gates-only"
        s.scopeNote = "没有任何移植验收项 → 退回装配口径（编得过 / 装配过 / 起得来），**不等于可用**"
        s.covered = s.pass + s.fail
        s.notVerified = s.unknown
        s.featurePass = s.pass
        if (s.covered > 0) {
            s.ratePercent = (s.pass * 100) / s.covered
        }
    }
    return s
}

/** 报告头（三段式的第一段）需要的上下文 */
public class ReportContext {
    public var project: String = ""
    public var bundleName: String = ""
    public var generatedAt: String = ""
    public var deviceSerial: String = ""
    public var version: String = ""

    public init(project: String) {
        this.project = project
    }
}

/** 渲染 Markdown 报告（三段式：做了什么 / 没做什么 / 需要你做什么） */
public func renderMarkdown(ctx: ReportContext, items: ArrayList<CheckItem>, stats: VerifyStats): String {
    var md = "# 迁移验证报告 · ${ctx.project}\n\n"
    md += "- 包名：${ctx.bundleName}\n"
    if (ctx.version != "") {
        md += "- 版本：${ctx.version}\n"
    }
    if (ctx.deviceSerial != "") {
        md += "- 设备：${ctx.deviceSerial}\n"
    }
    md += "- 生成时间：${ctx.generatedAt}\n\n"

    md += "## 一、做了什么\n\n"
    md += "移植验收通过率 **${stats.ratePercent}%**（通过 ${stats.featurePass} / 有结论 ${stats.covered}）\n\n"
    md += "- 口径：${stats.scopeNote}\n"
    if (stats.businessTotal > 0) {
        md += "- 业务功能 ${stats.businessTotal} 条属**原应用职责**，未逐条验证" +
            "（真机冒烟 ${stats.businessTested} 条，通过 ${stats.businessPass} 条）——不计入上面的百分比\n"
    }
    if (stats.notVerified > 0) {
        md += "- 注意：有 ${stats.notVerified} 项**未测**（不计入分母）：这个百分比只代表已测的那部分\n"
    }
    if (stats.limit > 0) {
        md += "- 平台限制 ${stats.limit} 项（降级方案已落地，已剔出分母）\n"
    }
    md += "\n"
    md += "| # | 功能项 | 判定 | 证据 |\n|---|---|---|---|\n"
    var i: Int64 = 1
    for (it in items) {
        md += "| ${i} | ${it.title} | ${verdictLabel(it.verdict)} | ${evidenceText(it)} |\n"
        i += 1
    }
    md += "\n"

    md += "## 二、没做什么\n\n"
    var missing: Int64 = 0
    for (it in items) {
        if (it.verdict == "unknown" || it.verdict == "fail") {
            md += "- **${it.title}**：${it.note}\n"
            missing += 1
        }
    }
    if (missing == 0) {
        md += "- 无（所有清单项都有证据）\n"
    }
    md += "\n"

    md += "## 三、需要你做什么\n\n"
    var todo: Int64 = 0
    for (it in items) {
        if (it.verdict == "fail") {
            md += "- 修 ${it.title}：${it.note}\n"
            todo += 1
        }
    }
    for (it in items) {
        if (it.verdict == "unknown") {
            md += "- 补证据 ${it.title}：${it.note}\n"
            todo += 1
        }
    }
    if (todo == 0) {
        md += "- 无（可进 P7 样本矩阵）\n"
    }
    return md
}

/** 渲染 HTML 报告（同一份数据，便于直接发给评审看） */
public func renderHtml(ctx: ReportContext, items: ArrayList<CheckItem>, stats: VerifyStats): String {
    var h = "<!doctype html>\n<html lang=\"zh-CN\"><head><meta charset=\"utf-8\">\n"
    h += "<title>迁移验证报告 · ${esc(ctx.project)}</title>\n"
    h += "<style>body{font-family:system-ui,sans-serif;max-width:960px;margin:24px auto;padding:0 16px;line-height:1.6}"
    h += "table{border-collapse:collapse;width:100%}td,th{border:1px solid #ddd;padding:6px 8px;font-size:14px}"
    h += "th{background:#f5f5f5;text-align:left}.pass{color:#0a7}.fail{color:#c00}.limit{color:#a60}.unknown{color:#888}"
    h += "h1{font-size:22px}h2{font-size:17px;margin-top:26px}</style></head><body>\n"
    h += "<h1>迁移验证报告 · ${esc(ctx.project)}</h1>\n<ul>\n"
    h += "<li>包名：${esc(ctx.bundleName)}</li>\n"
    if (ctx.version != "") {
        h += "<li>版本：${esc(ctx.version)}</li>\n"
    }
    if (ctx.deviceSerial != "") {
        h += "<li>设备：${esc(ctx.deviceSerial)}</li>\n"
    }
    h += "<li>生成时间：${esc(ctx.generatedAt)}</li>\n</ul>\n"

    h += "<h2>一、做了什么</h2>\n"
    h += "<p>移植验收通过率 <b>${stats.ratePercent}%</b>（通过 ${stats.featurePass} / 有结论 ${stats.covered}）</p>\n"
    h += "<p>口径：${esc(stats.scopeNote)}</p>\n"
    if (stats.businessTotal > 0) {
        h += "<p>业务功能 ${stats.businessTotal} 条属<b>原应用职责</b>，未逐条验证" +
            "（真机冒烟 ${stats.businessTested} 条，通过 ${stats.businessPass} 条）——不计入上面的百分比</p>\n"
    }
    if (stats.notVerified > 0) {
        h += "<p>注意：有 ${stats.notVerified} 项<b>未测</b>（不计入分母）：这个百分比只代表已测的那部分</p>\n"
    }
    if (stats.limit > 0) {
        h += "<p>平台限制 ${stats.limit} 项（降级方案已落地，已剔出分母）</p>\n"
    }
    h += "<table><tr><th>#</th><th>功能项</th><th>判定</th><th>证据</th></tr>\n"
    var i: Int64 = 1
    for (it in items) {
        h += "<tr><td>${i}</td><td>${esc(it.title)}</td>"
        h += "<td class=\"${it.verdict}\">${esc(verdictLabel(it.verdict))}</td>"
        h += "<td>${esc(evidenceText(it))}</td></tr>\n"
        i += 1
    }
    h += "</table>\n"

    h += "<h2>二、没做什么</h2>\n<ul>\n"
    var missing: Int64 = 0
    for (it in items) {
        if (it.verdict == "unknown" || it.verdict == "fail") {
            h += "<li><b>${esc(it.title)}</b>：${esc(it.note)}</li>\n"
            missing += 1
        }
    }
    if (missing == 0) {
        h += "<li>无（所有清单项都有证据）</li>\n"
    }
    h += "</ul>\n"

    h += "<h2>三、需要你做什么</h2>\n<ul>\n"
    var todo: Int64 = 0
    for (it in items) {
        if (it.verdict == "fail") {
            h += "<li>修 ${esc(it.title)}：${esc(it.note)}</li>\n"
            todo += 1
        }
    }
    for (it in items) {
        if (it.verdict == "unknown") {
            h += "<li>补证据 ${esc(it.title)}：${esc(it.note)}</li>\n"
            todo += 1
        }
    }
    if (todo == 0) {
        h += "<li>无（可进 P7 样本矩阵）</li>\n"
    }
    h += "</ul>\n</body></html>\n"
    return h
}

/** 判定 → 中文标签 */
public func verdictLabel(v: String): String {
    if (v == "pass") {
        return "通过"
    }
    if (v == "fail") {
        return "失败"
    }
    if (v == "limit") {
        return "平台限制"
    }
    return "未验证"
}

/** 证据列表 → 一行文本（空列表给"无证据"，别留空白让人以为通过） */
func evidenceText(it: CheckItem): String {
    if (it.evidence.size == 0) {
        return "无证据"
    }
    var s = ""
    for (e in it.evidence) {
        if (s != "") {
            s += "；"
        }
        s += e
    }
    return s
}

/** HTML 转义（报告要给外人看，正文里的 < > & 不能当标签） */
func esc(s: String): String {
    return s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("\"", "&quot;")
}

/**
 * 数 faultlog 里的崩溃记录条数（纯函数，真机实测踩过坑所以单独测）。
 *
 * 为什么不能"非空行就 +1"：`ls /data/log/faultlog/faultlogger/` 在权限不足时输出
 * `ls: ...: Permission denied`（2026-10-31 真机实测），把它当崩溃会**把"读不到"误判成"崩了"**，
 * 直接违反"未采集 ≠ 通过/失败"的口径。所以只认像崩溃记录的行。
 */
public func countCrashRecords(lsOut: String): Int64 {
    var n: Int64 = 0
    for (raw in lsOut.split("\n", -1)) {
        let line = raw.trimAscii()
        if (line == "") {
            continue
        }
        if (line.contains("Permission denied") || line.contains("No such file") || line.contains("total ")) {
            continue
        }
        if (line.endsWith(".log") || line.contains("crash") || line.startsWith("fault")) {
            n += 1
        }
    }
    return n
}

/** faultlog 目录是否**读不到**（权限/不存在）——读不到时报告里要写明，不能假装"零崩溃" */
public func faultlogUnreadable(lsOut: String): Bool {
    return lsOut.contains("Permission denied") || lsOut.contains("No such file")
}