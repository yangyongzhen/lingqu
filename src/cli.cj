package lingqu

import cjTauri.*
import std.collection.*
import stdx.encoding.json.*

/*
 * ③ `t2h:*` 的 **CLI 入口**（AI 接入计划第 3 步，2026-11-01）。
 *
 * 为什么必须有这一步：`t2h:scan/build/deploy/...` 一直只是**应用内 IPC 命令**
 * （页面 ↔ 应用），agent 的 bash 根本调不到。装了技能、写了 AGENTS.md 之后，
 * AI 也只会"讲"迁移怎么做，不会"做"——缺的就是一个能被 bash 调的可执行入口。
 *
 * 做法（**零重构**）：命令实现都是 `CommandHandler`，本身就是
 * `handle(name, JsonObject, IpcContext) -> JsonValue` 的纯数据接口；CLI 直接
 * `XxxCommand().handle(name, args, IpcContext("cli", IpcHub()))` 即可——
 * 不需要窗口、不需要 WebView，事件类输出走 hub 的 no-op sink（CLI 不需要推事件）。
 *
 * 三层：
 *   · `argvToJson(argv)`  纯函数：`scan --path X --verifyOnly` → `{scan:{path:X, verifyOnly:true}}`
 *   · `cliCommandNames()` 纯函数：可用的命令名（给 `--list` 与错误提示）
 *   · `dispatchCli(argv)` 有 IO：按名字挑 handler、执行、把结果序列化成 JSON 文本
 */

/** CLI 支持的命令（与注册表一致；GUI 专属的 quit/cjh_* 不开放） */
public let CLI_COMMANDS: Array<String> = [
    "migrate", "scan", "deps", "port", "revert", "decisions", "diagnose", "capability", "build", "hap", "sign",
    "deploy", "verify", "report", "probe", "batch", "resume", "env", "skill", "agent_context",
    "git_clone", "notes", "pr", "export", "autoport", "refs"
]

/** 允许的布尔开关（没有值就算 true；写成 `--x false` 也算 false） */
func cliIsBoolFlag(key: String): Bool {
    for (k in ["screenshot", "verifyOnly", "apply", "start", "all", "json", "wait", "applyPort",
               "preflight", "force", "shot", "checkMaterial", "run", "status", "allow-offline"]) {
        if (k == key) {
            return true
        }
    }
    return false
}

/** 纯函数：下一元素是不是布尔字面量（与 `boolArgOfText` 同一组词；#9） */
public func cliIsBoolText(s: String): Bool {
    let t = s.trimAscii()
    return t == "true" || t == "1" || t == "yes" || t == "on" ||
        t == "false" || t == "0" || t == "no" || t == "off"
}

/**
 * 纯函数：argv → `{命令: {参数}}`。
 *
 * 约定（给模型看，所以要好记）：
 *   `lingqu-cli scan --path E:/p --baseline b.json` → `{"scan":{"path":"E:/p","baseline":"b.json"}}`
 *   `lingqu-cli build --path E:/p --verifyOnly`      → 布尔开关不带值时算 true
 *   `lingqu-cli scan --path=E:/p`                     → 也认 `--k=v` 写法
 * 第一个非 `--` 参数是命令名；没有命令名返回空对象（调用方打印用法）。
 */
public func argvToJson(argv: Array<String>): JsonObject {
    let out = JsonObject()
    var cmd = ""
    for (a in argv) {
        if (a == "--list" || a == "-h" || a == "--help") {
            continue
        }
        if (!a.startsWith("--") && cmd == "") {
            cmd = a
            // 命令名一出现就占位：否则"不带任何开关"的命令（如 `lingqu-cli env`）
            // 解析出来是空对象，分派层会报"不认识的命令："（0.34.0 编译后实测踩到）
            out.put(cmd, JsonObject())
            continue
        }
        if (!a.startsWith("--")) {
            continue      // 多余的位置参数忽略（CLI 只用 --flag 形式）
        }
        var key = a[2..a.size]
        var value = ""
        var hasValue = false
        let eq = key.indexOf("=")
        match (eq) {
            case Some(i) =>
                value = key[(i + 1)..key.size]
                key = key[0..i]
                hasValue = true
            case None => ()
        }
        // 用 `--` 作为"这条命令行到此为止"没有意义（CLI 只解析自己的开关），保持简单
        if (key == "") {
            continue
        }
        match (out.get(cmd)) {
            case Some(v) =>
                match (v.kind()) {
                    case JsonKind.JsObject =>
                        if (hasValue) {
                            v.asObject().put(key, JsonString(value))
                        } else {
                            v.asObject().put(key, JsonBool(true))
                        }
                    case _ => ()
                }
            case None =>
                let args = JsonObject()
                if (hasValue) {
                    args.put(key, JsonString(value))
                } else {
                    args.put(key, JsonBool(true))
                }
                out.put(cmd, args)
        }
    }
    return out
}

/**
 * 纯函数：`--k v` 形态（值在下一个 argv 元素）要不要支持？
 *
 * 支持——但只在**纯解析**这一层判断：`argvToJson` 之上再走一遍，把
 * `{k:true, <下一个裸值>}` 这种形态粘起来。命令行习惯不容易统一，两种都认最省事。
 */
public func argvToJsonWithValues(argv: Array<String>): JsonObject {
    // 先把 `--k v` 归一成 `--k=v`，再交给 argvToJson（保持单一解析实现）
    let norm = ArrayList<String>()
    var i: Int64 = 0
    while (i < argv.size) {
        let a = argv[i]
        if (a.startsWith("--") && !a.contains("=")) {
            let isBool = cliIsBoolFlag(a[2..a.size])
            // 下一个元素不是开关 → 当作它的值；布尔开关只在下一元素是布尔字面量时才粘合
            // （#9：`--run false` 必须等价于 `--run=false`；否则 false 被当位置参数丢掉、仍为 true）
            if (i + 1 < argv.size && !argv[i + 1].startsWith("--")) {
                let nextIsValue = if (isBool) { cliIsBoolText(argv[i + 1]) } else { true }
                if (nextIsValue) {
                    norm.add(a + "=" + argv[i + 1])
                    i += 2
                    continue
                }
            }
        }
        norm.add(a)
        i += 1
    }
    return argvToJson(norm.toArray())
}

/** 纯函数：有没有命令名（没有就该打印用法） */
public func cliHasCommand(argv: Array<String>): Bool {
    for (a in argv) {
        if (!a.startsWith("--")) {
            return true
        }
    }
    return false
}

/** 纯函数：命令名是否受支持 */
public func cliCommandSupported(name: String): Bool {
    for (c in CLI_COMMANDS) {
        if (c == name) {
            return true
        }
    }
    return false
}

/** CLI 用法（打印给人和模型看） */
public func cliUsage(): String {
    var text = "lingqu-cli —— 灵渠迁移台的命令行入口（给 AI agent 的 bash 用）\n\n"
    text += "用法：lingqu-cli <命令> --键 值 … [--json]\n"
    text += "      lingqu-cli --list            列出可用命令\n\n"
    text += "可用命令：\n"
    for (c in CLI_COMMANDS) {
        text += "  ${c}\n"
    }
    text += "\n示例：\n"
    text += "  lingqu-cli migrate --path E:/work/habit-tree    # 一条命令跑完 8 步（跑到出结果才返回）\n"
    text += "  lingqu-cli scan --path E:/work/habit-tree\n"
    text += "  lingqu-cli build --path E:/work/habit-tree --verifyOnly\n"
    text += "  lingqu-cli sign --path E:/work/habit-tree\n"
    text += "  lingqu-cli sign --login                 # 自动签名第一步：AGC 登录（浏览器授权一次）\n"
    text += "  lingqu-cli sign --auto --path E:/work/habit-tree   # 自动签名全流程（设备/证书/profile/写回）\n"
    text += "  lingqu-cli sign --checkMaterial --path E:/work/habit-tree\n" +
        "                                         # 只查材料配套性（证书/.p12/profile 是不是一套），纯读盘、秒级；\n" +
        "                                         # 拦得住 hvigor 的 11111002 与装机的 9568322，别等它跑三分钟\n"
    text += "  lingqu-cli resume --path E:/work/habit-tree\n"
    text += "  lingqu-cli verify --path E:/work/habit-tree\n"
    text += "  lingqu-cli probe --path E:/work/habit-tree --auto --max 8\n" +
        "                                         # 自动验证：不用先知道按钮叫什么，自己枚举版面里能点的文本逐个点\n"
    text += "  lingqu-cli probe --path E:/work/habit-tree --feature pick_m3u8_file --click-file ./pick.txt\n"
    text += "                                         # 真机上点一下再判定：版面冒出新内容/日志命中期望行=pass，什么都没变=fail\n"
    text += "                                         # --click-file / --expect-log-file：中文文本一律走 UTF-8 文件（argv 传中文会崩，§4-119）\n"
    text += "  lingqu-cli probe --path E:/work/habit-tree --event download_done --click-file ./pick.txt --expect-log-file ./evt.txt\n"
    text += "                                         # 验「后端事件回投」：点一次触发事件，运行日志出现 evt.txt 那行才算 pass\n"
    text += "                                         # 结论写 `event:download_done`，verify 据此把该事件判 pass（不带 --expect-log 会拒跑）\n"
    text += "  lingqu-cli probe --path E:/work/habit-tree --event main-window-visibility-changed --trigger restart --expect-log-file ./evt.txt\n"
    text += "                                         # 非点击触发（点不出来的事件）：--trigger click|launch|restart|deeplink|shell|observe（空=click）\n"
    text += "                                         # deeplink 配 --uri / --uri-file，shell 配 --cmd / --cmd-file；--ability 默认 EntryAbility，--bundle 默认取 deploy/AppScope\n"
    text += "                                         # 非点击触发必须带 --expect-log（证据仍只认日志行，版面变化不算数）\n"
    text += "  lingqu-cli notes --path E:/work/habit-tree --action archive --to user\n" +
        "                                         # 已入库经验并入**用户级**认知层 ~/.lingqu/flywheel/lessons.md（不登录、不提 PR 也能积累）\n"
    text += "  lingqu-cli notes --path E:/work/habit-tree --action archive --to repo\n" +
        "                                         # 只留在候选草稿里，等你提 PR 给公共仓（不写用户级）\n"
    text += "  lingqu-cli notes --action fp-add --body ./fp.json\n" +
        "                                         # 写用户级错误指纹（body 走 UTF-8 文件；缺 id 自动编号 FP-U001）\n" +
        "                                         # 下一次 diagnose / migrate 就会命中它（用户级排前，同 id 用你的版本）\n"
    text += "  lingqu-cli notes --action fp-list        # 合并库：内置 + 用户级，每条带 source\n"
    text += "  lingqu-cli notes --action digest         # 回显「任务书会带的已入库经验摘要」（--max 改条数，默认 8）\n"
    text += "  lingqu-cli refs --action append --path E:/work/habit-tree --body-file .lingqu/ref-in.json\n" +
        "                                         # 事实层：文档↔补丁关联（#36）——docId/api/files/patch/quote/adopted/verifyRef；\n" +
        "                                         # 中文内容走文件（§4-119）；adopted:false = 检索后未采用（单独标明）\n"
    text += "  lingqu-cli refs --action list --path E:/work/habit-tree\n" +
        "                                         # 读 .lingqu/refs/<工程>.json（采用 / 检索未采用分开计数）\n"
    text += "  lingqu-cli refs --action review --path E:/work/habit-tree --patch <规则号或文件名>\n" +
        "                                         # 复查一条补丁：直接返回文档原文摘录 + 后续设备验证记录（不调模型）\n"
    text += "  lingqu-cli autoport --path E:/work/habit-tree\n" +
        "                                         # **无界面**准备现场 + 生成任务书（与界面同源），打印可直接跑的 cjh 命令\n"
    text += "  lingqu-cli autoport --path . --run      # 真起一轮（状态写 .lingqu/agent/cli-run.json，进度原文写 cli-run.log）\n"
    text += "  lingqu-cli autoport --path . --status   # 只读回看那一轮（state/verdict/elapsed/tools/lastTool/logTail），绝不重跑\n"
    text += "说明：命令与界面上的按钮一一对应（同一份实现），结果同时落工程里的 .lingqu/。\n"
    text += "退出码：0 = ok；1 = 失败或参数不全（stderr 里会是 JSON 的错误原因）。\n"
    return text
}

/** CLI 一次调用的结果 */
public class CliResult {
    public var exitCode: Int64 = 0
    public var json: String = ""
    public var error: String = ""
}

/**
 * 执行一条 CLI 命令：挑 handler → 调 `handle` → 序列化结果。
 *
 * 注意：这里刻意**不做参数校验**——校验在各自命令里（界面上同一套），CLI 只是"另一个前端"。
 * 这样界面和 CLI 的行为永远一致，不会出现"CLI 能跑、界面报错"这种分叉。
 */
public func dispatchCli(argv: Array<String>): CliResult {
    let r = CliResult()
    if (!cliHasCommand(argv)) {
        r.exitCode = 1
        r.error = cliUsage()
        return r
    }
    let parsed = argvToJsonWithValues(argv)
    var cmd = ""
    var args = JsonObject()
    for ((k, v) in parsed.getFields()) {
        cmd = k
        match (v.kind()) {
            case JsonKind.JsObject => args = v.asObject()
            case _ => ()
        }
    }
    if (!cliCommandSupported(cmd)) {
        r.exitCode = 1
        r.error = "不认识的命令：${cmd}\n\n" + cliUsage()
        return r
    }
    // CLI 用不上上下文：窗口名固定 "cli"，hub 的 jsSink 是 no-op（不往任何前端推事件）
    let ctx = IpcContext("cli", IpcHub())
    let fullName = "t2h:${cmd}"
    var out: JsonValue = JsonBool(false)
    try {
        out = runCliHandler(cmd, fullName, args, ctx)
    } catch (e: Exception) {
        r.exitCode = 1
        r.error = "执行 ${fullName} 失败：${e}"
        return r
    }
    r.json = out.toJsonString()
    // 退出码看返回体里的 ok（各命令都带这个字段）；没有 ok 字段按成功处理
    match (out.kind()) {
        case JsonKind.JsObject =>
            match (out.asObject().get("ok")) {
                case Some(b) =>
                    match (b.kind()) {
                        case JsonKind.JsBool => r.exitCode = if (b.asBool().getValue()) { 0 } else { 1 }
                        case _ => r.exitCode = 0
                    }
                case None => r.exitCode = 0
            }
        case _ => r.exitCode = 0
    }
    return r
}

/**
 * ④ 一键执行的安全边界（纯函数）：哪些命令**允许从对话里一键跑**。
 *
 * 原则：**只读或幂等可回滚**的放开；会动真机、会改用户工程、会长时间占用机器的，一律要人点界面。
 * 这不是技术限制，是安全设计——AI 建议的命令点一下就执行，出错代价必须可控。
 */
public func cliRunAllowed(cmd: String, args: JsonObject): (Bool, String) {
    let readOnly = ["scan", "deps", "resume", "report", "verify", "env", "diagnose", "capability", "batch", "git_clone"]
    for (c in readOnly) {
        if (c == cmd) {
            return (true, "")
        }
    }
    if (cmd == "build") {
        // 编译耗时以分钟计，但从对话里跑一次是常见需求；只读模式（verifyOnly）更安全
        return (true, "")
    }
    if (cmd == "sign") {
        // 体检是只读；--apply 会改工程的 build-profile.json5 → 必须人点界面
        if (cliFlagOn(args, "apply")) {
            return (false, "sign --apply 会改工程的 build-profile.json5，请在 ⑤ 屏点「写回签名配置」")
        }
        return (true, "")
    }
    if (cmd == "skill" || cmd == "agent_context") {
        let action = cliStrOf(args, "action")
        if (action == "install" || action == "remove") {
            // 写 ~/.cjh 与工程 AGENTS.md：允许（幂等且可移除），但要留下说明
            let written = if (cmd == "skill") { "~/.cjh/skills" } else { "工程 AGENTS.md 的受管区块" }
            return (true, "会写 ${written}")
        }
        return (true, "")
    }
    if (cmd == "refs") {
        // 只写工程的 `.lingqu/refs` 事实层落档（幂等，不改源码）→ 允许；但要说清会写哪里
        return (true, "会写工程的 .lingqu/refs 文档↔补丁落档（只动落档，不改源码）")
    }
    if (cmd == "hap") {
        return (false, "装配 HAP 耗时以分钟计且有产物，请在 ⑤ 屏点「装配 HAP」")
    }
    if (cmd == "port") {
        return (false, "规则改造会改用户工程源码，请在 ④ 屏「预览改造」→「应用」")
    }
    if (cmd == "revert") {
        return (false, "回滚会覆盖工作区文件，请在 ④ 屏点「回滚」")
    }
    if (cmd == "deploy") {
        return (false, "真机部署会安装并启动应用，请在 ⑥ 屏点「安装并启动」")
    }
    if (cmd == "migrate") {
        // 一键迁移会改用户工程、占机器几分钟、还可能动真机：只允许在「一键迁移」屏由人点开始。
        // （agent 自己要用整条链，走 `lingqu-cli migrate --path …`，那条路是 bash 直调、有人盯着。）
        return (false, "一键迁移会改工程并占用机器几分钟，请在「一键迁移」屏点「开始」")
    }
    if (cmd == "autoport") {
        // 无界面入口：会写任务书 + 装技能 + 改工程 AGENTS.md，并起一整轮 agent
        return (false, "AI 自动迁移要起一整轮 agent，请在「一键迁移」屏点开始；命令行里可直跑 `lingqu-cli autoport --path .`")
    }
    if (cmd == "decisions") {
        return (false, "人工决策要留痕到落档，请在 ④ 屏操作")
    }
    return (false, "不开放的命令：${cmd}")
}

/**
 * ⑤ 允许**自动执行**的命令（G3，比 `cliRunAllowed` 更严一档，纯函数）。
 *
 * 分层理由：`cliRunAllowed` 管的是"人点一下按钮，这条能不能跑"；这里管的是
 * "**没人点**，agent 建议了就直接跑"——代价必须是零：
 *   · 只读或幂等（scan/deps/resume/report/verify/env/diagnose/batch/sign 体检）
 *   · 不产生产物、不改工程、不占机器分钟级（所以 build/hap/port/revert/deploy 一律不进）
 * 与 `cliRunAllowed` 是**合取**关系：前者说不行，这里也一定不行（比如 `sign --apply`）。
 */
public let CLI_AUTO_OK: Array<String> = [
    "scan", "deps", "sign", "verify", "report", "batch", "resume", "env", "diagnose", "capability"
]

public func cliAutoRunAllowed(cmd: String, args: JsonObject): Bool {
    let (allowed, _) = cliRunAllowed(cmd, args)
    if (!allowed) {
        return false
    }
    for (c in CLI_AUTO_OK) {
        if (c == cmd) {
            return true
        }
    }
    return false
}


/** 参数里某个布尔开关是否开着（`true` 或非空字符串都算开） */
func cliFlagOn(args: JsonObject, key: String): Bool {
    match (args.get(key)) {
        case Some(v) =>
            match (v.kind()) {
                case JsonKind.JsBool => return v.asBool().getValue()
                case JsonKind.JsString => return v.asString().getValue() != ""
                case JsonKind.JsInt => return v.asInt().getValue() != 0
                case _ => return false
            }
        case None => return false
    }
}

/** 参数里的字符串值（没有给空串） */
func cliStrOf(args: JsonObject, key: String): String {
    match (args.get(key)) {
        case Some(v) =>
            match (v.kind()) {
                case JsonKind.JsString => return v.asString().getValue()
                case _ => return ""
            }
        case None => return ""
    }
}

/**
 * 纯函数：从 AI 回复里**抽出它建议的命令**（`lingqu-cli <cmd> --k v …`）。
 *
 * 只认以 `lingqu-cli` 开头的片段——不猜"它可能是想说某个命令"。抽出来的是**命令名 + 原始参数串**，
 * 参数解析交给 `argvToJsonWithValues`（同一条解析实现，避免两套口径）。
 * 去重按整行，防止模型把同一条命令写两遍。
 */
public func cliSuggestParse(text: String): ArrayList<String> {
    let out = ArrayList<String>()
    let seen = ArrayList<String>()
    for (line in text.split("\n")) {
        var t = line.trimAscii()
        // 去掉 markdown 列表符号与行内码反引号
        while (t.startsWith("- ") || t.startsWith("* ") || t.startsWith("`")) {
            if (t.startsWith("`")) {
                t = t[1..t.size]
            } else {
                t = t[2..t.size]
            }
        }
        let idx = t.indexOf("lingqu-cli ")
        if (idx != 0) {
            continue
        }
        // 截到行内码结束或行尾
        var cand = t
        let endTick = cand.indexOf("`")
        match (endTick) {
            case Some(i) => cand = cand[0..i]
            case None => ()
        }
        cand = cand.trimAscii()
        if (cand.size <= "lingqu-cli ".size) {
            continue
        }
        var dup = false
        for (s in seen) {
            if (s == cand) {
                dup = true
            }
        }
        if (dup) {
            continue
        }
        seen.add(cand)
        out.add(cand)
    }
    return out
}

/**
 * 把一条建议（`lingqu-cli scan --path .`）拆成 argv（去掉 `lingqu-cli` 本身）。
 *
 * #12：按 shell 风格分词——单/双引号包裹的片段整体作为一个 argv（去掉包裹引号），
 * 引号外的空白才是分隔符。旧实现 `split(" ")` 会把 Windows 含空格路径拆坏
 * （`--path "C:\Users\John Doe\proj"` → `"C:\Users\John` + `Doe\proj"`）。
 * 反斜杠不当作转义符（Windows 路径靠它），引号内只识别同种引号闭合。
 */
public func cliSuggestArgv(suggestion: String): Array<String> {
    let out = ArrayList<String>()
    let bs = suggestion.toArray()
    let cur = ArrayList<Byte>()
    var inSingle = false
    var inDouble = false
    var tokenStarted = false
    var i: Int64 = 0
    while (i < bs.size) {
        let b = bs[i]
        if (inSingle) {
            if (b == 39) {
                inSingle = false
            } else {
                cur.add(b)
            }
        } else if (inDouble) {
            if (b == 34) {
                inDouble = false
            } else {
                cur.add(b)
            }
        } else if (b == 34) {
            inDouble = true
            tokenStarted = true
        } else if (b == 39) {
            inSingle = true
            tokenStarted = true
        } else if (b == 32 || b == 9 || b == 10 || b == 13) {
            if (tokenStarted) {
                let tok = String.fromUtf8(cur.toArray())
                if (tok != "lingqu-cli") {
                    out.add(tok)
                }
                cur.clear()
                tokenStarted = false
            }
        } else {
            cur.add(b)
            tokenStarted = true
        }
        i += 1
    }
    if (tokenStarted) {
        let tok = String.fromUtf8(cur.toArray())
        if (tok != "lingqu-cli") {
            out.add(tok)
        }
    }
    return out.toArray()
}

/** 纯函数：从上一步 argv 里取命令名（第一个非 `--` 元素） */
public func cliArgvCommand(argv: Array<String>): String {
    for (a in argv) {
        if (!a.startsWith("--")) {
            return a
        }
    }
    return ""
}
/** 命令名 → handler（新增命令时两处一起加：这里 + `main.build()` 的 register） */
func runCliHandler(cmd: String, fullName: String, args: JsonObject, ctx: IpcContext): JsonValue {
    if (cmd == "migrate") {
        // CLI 一律等它跑完（--wait 由这里强制打开）：命令行要的是"一行命令跑到出结果"
        args.put("wait", JsonBool(true))
        return MigrateCommand().handle(fullName, args, ctx)
    }
    if (cmd == "scan") {
        return ScanCommand().handle(fullName, args, ctx)
    }
    if (cmd == "deps") {
        return DepsCommand().handle(fullName, args, ctx)
    }
    if (cmd == "port") {
        return PortCommand().handle(fullName, args, ctx)
    }
    if (cmd == "pr") {
        // 阶段 2（0.39.114）：`pr_prepare` 原先只有 IPC 入口，agent 在 bash 里跑不到——
        // 工具是它的手，CLI 必须同款可达（§0.1）
        return PrPrepareCommand().handle(fullName, args, ctx)
    }
    if (cmd == "revert") {
        return RevertCommand().handle(fullName, args, ctx)
    }
    if (cmd == "decisions") {
        return DecisionsCommand().handle(fullName, args, ctx)
    }
    if (cmd == "diagnose") {
        return DiagnoseCommand().handle(fullName, args, ctx)
    }
    if (cmd == "capability") {
        return CapabilityCommand().handle(fullName, args, ctx)
    }
    if (cmd == "build") {
        return BuildCommand().handle(fullName, args, ctx)
    }
    if (cmd == "hap") {
        return HapCommand().handle(fullName, args, ctx)
    }
    if (cmd == "sign") {
        return SignCommand().handle(fullName, args, ctx)
    }
    if (cmd == "deploy") {
        return DeployCommand().handle(fullName, args, ctx)
    }
    if (cmd == "verify") {
        return VerifyCommand().handle(fullName, args, ctx)
    }
    if (cmd == "probe") {
        // 真机点按探针：没有 GUI 入口（它是 agent 的手），直接走实现，不注册 IPC 命令。
        // `--auto`：不用谁知道按钮叫什么，自己去版面里枚举能点的文本逐个点（自动验证的入口）。
        if (argBool(args, "auto", false)) {
            return runProbeAuto(args)
        }
        return runProbe(args)
    }
    if (cmd == "report") {
        return ReportCommand().handle(fullName, args, ctx)
    }
    if (cmd == "export") {
        // 把迁移后的工程复制到独立目录沉淀（成果归档/提交用）
        return ExportCommand().handle(fullName, args, ctx)
    }
    if (cmd == "batch") {
        return BatchCommand().handle(fullName, args, ctx)
    }
    if (cmd == "autoport") {
        // 无界面入口（0.39.153 / 0.39.155）：
        //   --status 只读回看（不重跑）；--run 真起一轮（写 cli-run.json + cli-run.log）；默认只准备现场+出任务书
        if (argBool(args, "status", false)) {
            return autoPortRunStatusOf(args)
        }
        if (argBool(args, "run", false)) {
            return runAutoPortHeadlessRound(args)
        }
        return prepareAutoPortHeadless(args)
    }
    if (cmd == "resume") {
        return ResumeCommand().handle(fullName, args, ctx)
    }
    if (cmd == "env") {
        return EnvCommand().handle(fullName, args, ctx)
    }
    if (cmd == "notes") {
        return NotesCommand().handle(fullName, args, ctx)
    }
    if (cmd == "refs") {
        return RefsCommand().handle(fullName, args, ctx)
    }
    if (cmd == "git_clone") {
        return GitCloneCommand().handle(fullName, args, ctx)
    }
    if (cmd == "skill") {
        return SkillCommand().handle(fullName, args, ctx)
    }
    return AgentContextCommand().handle(fullName, args, ctx)
}
