/**
 * 规则 R2-PORT-022 / 023 / 024：鸿蒙**启动期**三连环（2026-12-06 在 HuLa 真机逐个挖出来的）。
 *
 * 三者都会让应用「起来 0.5 s 就 signal:6」，而现场只有 `libappspawn_helper(exit+144)`
 * （= 应用自己 `exit(1)`），日志插件此时往往还没起来 ⇒ 没有日志、没有 Rust 栈，极难查。
 * 所以把三处的**修法**直接做成确定性规则，别再指望 agent 现场推。
 *
 * | 规则 | 现象 | 修法 |
 * |---|---|---|
 * | 022 | `failed to initialize plugin \`http\`: Operation not permitted` | 把 `tauri_plugin_http::init()` 从通用链摘出，只在非鸿蒙注册 |
 * | 023 | `failed to initialize plugin \`log\`: … EPERM` | 日志文件目标从 `TargetKind::LogDir` 换成沙箱目录（`LogDir` 在鸿蒙不可写） |
 * | 024 | `Failed to load configuration: … resource not find: unknown path` | 配置加载并入"内嵌 yaml"分支，别用 `resource_dir()` |
 *
 * 纪律（三条都一样）：
 *   ① **只改认得出的形状**——形状不符就跳过并说明，不猜；
 *   ② 幂等：带各自 `lingqu: R2-PORT-0xx` 标记就跳过；
 *   ③ 改的是应用自己的源码，全部走命令层的"备份 → 整份写回"，可 `revert` 回滚。
 */

package lingqu.port

import std.collection.*
import std.fs.*

public let HTTP_PLUGIN_RULE_ID: String = "R2-PORT-022"
public let LOG_TARGET_RULE_ID: String = "R2-PORT-023"
public let RESDIR_CONFIG_RULE_ID: String = "R2-PORT-024"
public let HTTP_PLUGIN_MARKER: String = "lingqu: R2-PORT-022"
public let LOG_TARGET_MARKER: String = "lingqu: R2-PORT-023"
public let RESDIR_CONFIG_MARKER: String = "lingqu: R2-PORT-024"

/** 沙箱里给日志用的目录（HarmonyOS 5 的 filesDir） */
public let OHOS_LOG_DIR: String = "/data/storage/el2/base/haps/entry/files/logs"

/** 纯函数产物：整份新文本 + 是否改动 + 说明 */
public class RustFix {
    public var changed: Bool = false
    public var text: String = ""
    public var note: String = ""

    public init() {}
}

func fixLinesOf(text: String): ArrayList<String> {
    let out = ArrayList<String>()
    for (l in text.replace("\r\n", "\n").split("\n", -1)) {
        out.add(l)
    }
    return out
}

/** 行首空格数（缩进），逐字节判 32，避免依赖 trimLeft 之类不存在的 API */
func fixIndentOf(line: String): Int64 {
    var i: Int64 = 0
    while (i < line.size) {
        if (line[i] == 32) {
            i += 1
        } else {
            break
        }
    }
    return i
}

func fixIndentTextOf(line: String): String {
    return line[0..fixIndentOf(line)]
}

// ===== R2-PORT-022：`tauri_plugin_http::init()` 只在桌面注册 =====

/**
 * 纯函数：把链式 `.plugin(tauri_plugin_http::init())` 摘出来，改成 cfg 门控的独立注册。
 *
 * 形状要求：该行 trim 后以 `.plugin(` 开头（即确实在 builder 链上），且能找到语句结束行（以 `;` 结尾）。
 * 不满足就跳过并说明——不猜。
 */
public func desktopOnlyHttpPlugin(text: String): RustFix {
    let fix = RustFix()
    fix.text = text
    if (!text.contains("tauri_plugin_http::init()")) {
        fix.note = "没有 `tauri_plugin_http::init()`——不适用"
        return fix
    }
    if (text.contains(HTTP_PLUGIN_MARKER)) {
        fix.note = "已经处理过（有 ${HTTP_PLUGIN_MARKER}）——跳过"
        return fix
    }
    let lines = fixLinesOf(text)
    var idx: Int64 = -1
    var i: Int64 = 0
    while (i < Int64(lines.size)) {
        if (lines[i].contains("tauri_plugin_http::init()")) {
            idx = i
            break
        }
        i += 1
    }
    if (idx < 0) {
        fix.note = "找不到注册行——跳过"
        return fix
    }
    let line = lines[idx]
    if (!line.trimAscii().startsWith(".plugin(")) {
        fix.note = "`tauri_plugin_http::init()` 不在 builder 链上（不是 .plugin(...) 形态）——需人工处理"
        return fix
    }
    // 语句结束：从 idx 起第一处 trim 后以 ; 结尾的行
    var endIdx: Int64 = -1
    i = idx
    while (i < Int64(lines.size)) {
        if (lines[i].trimAscii().endsWith(";")) {
            endIdx = i
            break
        }
        i += 1
    }
    if (endIdx < 0) {
        fix.note = "找不到该语句的结束行（没有以 ; 结尾的行）——跳过"
        return fix
    }
    let indent = fixIndentTextOf(line)
    let out = ArrayList<String>()
    i = 0
    while (i < Int64(lines.size)) {
        if (i == idx) {
            out.add("${indent}// ${line.trimAscii()}   // ${HTTP_PLUGIN_MARKER}")
        } else {
            out.add(lines[i])
        }
        if (i == endIdx) {
            out.add("")
            out.add("${indent}// ${HTTP_PLUGIN_MARKER}：鸿蒙上 init 返回 EPERM ⇒ 整条 run() 失败、进程 exit(1)")
            out.add("${indent}#[cfg(not(target_env = \"ohos\"))]")
            out.add("${indent}let builder = builder.plugin(tauri_plugin_http::init());")
        }
        i += 1
    }
    fix.changed = true
    fix.text = joinLines(out.toArray())
    fix.note = "把 `tauri_plugin_http` 从通用插件链摘出，只在非鸿蒙注册（鸿蒙 init 返回 EPERM）"
    return fix
}

/**
 * 通用版：把链式 `.plugin(<call>)` 摘出来，改成 `#[cfg(not(target_env = "ohos"))]` 的独立注册。
 *
 * `call` 形如 `tauri_plugin_http::init()`；`marker` 每条调用各一个（幂等判据）。
 * 形状不符（不在 builder 链上 / 找不到语句结束）就跳过并说明——不猜。
 */
public func desktopOnlyPluginCall(text: String, call: String, marker: String, why: String): RustFix {
    let fix = RustFix()
    fix.text = text
    if (!text.contains(call)) {
        fix.note = "没有 `${call}`——不适用"
        return fix
    }
    if (text.contains(marker)) {
        fix.note = "已经处理过（有 ${marker}）——跳过"
        return fix
    }
    let lines = fixLinesOf(text)
    var idx: Int64 = -1
    var i: Int64 = 0
    while (i < Int64(lines.size)) {
        let t = lines[i].trimAscii()
        // 只认"还在链上、且没被注掉"的那一行（幂等标记也可能出现在注释里）
        if (lines[i].contains(call) && !t.startsWith("//")) {
            idx = i
            break
        }
        i += 1
    }
    if (idx < 0) {
        fix.note = "找不到注册行（可能已注释）——跳过"
        return fix
    }
    let line = lines[idx]
    if (!line.trimAscii().startsWith(".plugin(")) {
        fix.note = "`${call}` 不在 builder 链上（不是 .plugin(...) 形态）——需人工处理"
        return fix
    }
    var endIdx: Int64 = -1
    i = idx
    while (i < Int64(lines.size)) {
        if (lines[i].trimAscii().endsWith(";")) {
            endIdx = i
            break
        }
        i += 1
    }
    if (endIdx < 0) {
        fix.note = "找不到该语句的结束行（没有以 ; 结尾的行）——跳过"
        return fix
    }
    let indent = fixIndentTextOf(line)
    let out = ArrayList<String>()
    i = 0
    while (i < Int64(lines.size)) {
        if (i == idx) {
            out.add("${indent}// ${line.trimAscii()}   // ${marker}")
        } else {
            out.add(lines[i])
        }
        if (i == endIdx) {
            out.add("")
            out.add("${indent}// ${marker}：鸿蒙上 ${why} ⇒ 整条 run() 失败、进程 exit(1)")
            out.add("${indent}#[cfg(not(target_env = \"ohos\"))]")
            out.add("${indent}let builder = builder.plugin(${call});")
        }
        i += 1
    }
    fix.changed = true
    fix.text = joinLines(out.toArray())
    fix.note = "把 `${call}` 从通用插件链摘出，只在非鸿蒙注册（鸿蒙上 ${why}）"
    return fix
}

// ===== R2-PORT-023：日志文件目标换成沙箱目录 =====

/** 023 注入的 helper（自包含；`Target` / `TargetKind` 在该文件里本来就有） */
func sandboxLogTargetHelperOf(): String {
    var s = ""
    s += "\n// ${LOG_TARGET_MARKER}：鸿蒙上 TargetKind::LogDir 解析到不可写路径 ⇒ 日志插件 init 返回 EPERM\n"
    s += "// ⇒ 整条 run() 失败、进程 exit(1)。这里按平台分流，鸿蒙写沙箱。\n"
    s += "#[allow(dead_code)]\n"
    s += "fn lingqu_log_target() -> Target {\n"
    s += "    #[cfg(not(target_env = \"ohos\"))]\n"
    s += "    {\n"
    s += "        Target::new(TargetKind::LogDir {\n"
    s += "            file_name: Some(\"logs\".to_string()),\n"
    s += "        })\n"
    s += "    }\n"
    s += "    #[cfg(target_env = \"ohos\")]\n"
    s += "    {\n"
    s += "        Target::new(TargetKind::Folder {\n"
    s += "            path: std::path::PathBuf::from(\"${OHOS_LOG_DIR}\"),\n"
    s += "            file_name: Some(\"logs\".to_string()),\n"
    s += "        })\n"
    s += "    }\n"
    s += "}\n"
    return s
}

/**
 * 纯函数：把 `Target::new(TargetKind::LogDir { file_name: ... })` 换成 `lingqu_log_target()` 并注入 helper。
 *
 * 只认「三行形状」：`Target::new(TargetKind::LogDir` / `file_name: …` / `}),`。
 * 形状不符（单行写法、或不在数组里）就跳过并说明。
 */
public func sandboxLogTarget(text: String): RustFix {
    let fix = RustFix()
    fix.text = text
    if (!text.contains("TargetKind::LogDir")) {
        fix.note = "没有 `TargetKind::LogDir`——不适用"
        return fix
    }
    if (text.contains("lingqu_log_target")) {
        fix.note = "已经处理过（有 lingqu_log_target）——跳过"
        return fix
    }
    let lines = fixLinesOf(text)
    var start: Int64 = -1
    var i: Int64 = 0
    while (i < Int64(lines.size)) {
        if (lines[i].contains("Target::new(TargetKind::LogDir")) {
            start = i
            break
        }
        i += 1
    }
    if (start < 0) {
        fix.note = "找不到 `Target::new(TargetKind::LogDir`（可能是单行写法或已被改写）——需人工处理"
        return fix
    }
    if (start + 2 >= Int64(lines.size)) {
        fix.note = "`TargetKind::LogDir` 结构不完整——跳过"
        return fix
    }
    if (!lines[start + 1].contains("file_name:")) {
        fix.note = "第二行不是 `file_name:`（形状不符）——需人工处理"
        return fix
    }
    if (lines[start + 2].trimAscii() != "})," && lines[start + 2].trimAscii() != "})") {
        fix.note = "第三行不是收尾 `}),`（形状不符）——需人工处理"
        return fix
    }
    let indent = fixIndentTextOf(lines[start])
    let out = ArrayList<String>()
    i = 0
    while (i < Int64(lines.size)) {
        if (i == start) {
            out.add("${indent}lingqu_log_target(),   // ${LOG_TARGET_MARKER}")
            i = start + 3
            continue
        }
        out.add(lines[i])
        i += 1
    }
    fix.changed = true
    fix.text = joinLines(out.toArray()) + sandboxLogTargetHelperOf()
    fix.note = "日志文件目标改成 `lingqu_log_target()`：鸿蒙写沙箱 ${OHOS_LOG_DIR}（LogDir 在鸿蒙不可写 ⇒ init EPERM）"
    return fix
}

// ===== R2-PORT-024：配置加载并入内嵌分支（别用 resource_dir） =====

/**
 * 纯函数：把配置加载的 `#[cfg(not(target_os = "android"))]` / `#[cfg(target_os = "android")]`
 * 扩成"android **或** ohos"，让鸿蒙也走文件里已有的"内嵌 yaml"分支。
 *
 * 前提：文件里确实调了 `resource_dir()`（否则不是这类文件，别乱改）。
 * 幂等：已经出现 `target_env = "ohos"` 就跳过。
 */
public func embeddedConfigForOhos(text: String): RustFix {
    let fix = RustFix()
    fix.text = text
    if (!text.contains("resource_dir()")) {
        fix.note = "没有 `resource_dir()`——不适用"
        return fix
    }
    if (text.contains("target_env = \"ohos\"")) {
        fix.note = "已经并入 ohos 分支——跳过"
        return fix
    }
    let notAndroid = "#[cfg(not(target_os = \"android\"))]"
    let notAndroidOhos = "#[cfg(not(any(target_os = \"android\", target_env = \"ohos\")))]"
    let android = "#[cfg(target_os = \"android\")]"
    let androidOhos = "#[cfg(any(target_os = \"android\", target_env = \"ohos\"))]"
    var n: Int64 = 0
    var t = text
    while (t.contains(notAndroid)) {
        t = t.replace(notAndroid, notAndroidOhos)
        n += 1
    }
    while (t.contains(android)) {
        t = t.replace(android, androidOhos)
        n += 1
    }
    if (n == 0) {
        fix.note = "文件里有 `resource_dir()`，但没找到 android 分支的 cfg——需人工判断"
        return fix
    }
    fix.changed = true
    fix.text = t
    fix.note = "把 ${n} 处 android 分支的 cfg 扩到 ohos ⇒ 鸿蒙也走内嵌 yaml，绕开 resource_dir()（鸿蒙不支持资源目录）"
    return fix
}

// ===== 文件定位（022/024 要找到"含锚点的那份 .rs"） =====

func collectRsInto(dir: String, out: ArrayList<String>, depth: Int64): Unit {
    if (depth > 4) {
        return
    }
    var entries: Array<FileInfo> = []
    try {
        entries = Directory.readFrom(dir)
    } catch (e: Exception) {
        return
    }
    for (f in entries) {
        let child = "${dir}/${f.name}"
        if (f.isDirectory()) {
            collectRsInto(child, out, depth + 1)
        } else if (f.name.endsWith(".rs")) {
            out.add(child)
        }
    }
}

/** 在 `srcDir` 下递归找第一份含 `needle` 的 .rs；找不到返回空串 */
/**
 * 022 的"按当前文件内容重算"版本（写回用）。
 *
 * 为什么需要（2026-12-06 干净 HuLa 端到端实测）：`port` 会**先算完全部规则再逐条写回**，
 * 而 022/023 常常改**同一份** `common/init.rs`——023 的 `after` 是基于"022 写之前"的内容算的，
 * 一写就把 022 的改动冲掉（实测文件里 http 那行又变回未注掉）。
 * 所以写回时必须**重新读当前内容再跑一遍变换**（变换本身幂等，顺序无关）。
 */
public func reapplyHttpPluginOf(path: String): String {
    let before = readFixTextOf(path)
    if (before.size == 0 || path.size == 0) {
        return ""
    }
    var text = before
    text = desktopOnlyPluginCall(text, "tauri_plugin_http::init()", HTTP_PLUGIN_MARKER,
        "init 返回 EPERM").text
    text = desktopOnlyPluginCall(text, "tauri_plugin_dialog::init()",
        "${HTTP_PLUGIN_MARKER}（dialog）", "rfd 没有可用后端（GTK/D-Bus 都没有）").text
    if (text == before) {
        return ""
    }
    return text
}

/** 023 的写回版本（理由同 `reapplyHttpPluginOf`） */
public func reapplyLogTargetOf(path: String): String {
    let before = readFixTextOf(path)
    if (before.size == 0 || path.size == 0) {
        return ""
    }
    let f = sandboxLogTarget(before)
    if (!f.changed) {
        return ""
    }
    return f.text
}

/** 024 的写回版本（理由同 `reapplyHttpPluginOf`） */
public func reapplyResDirConfigOf(path: String): String {
    let before = readFixTextOf(path)
    if (before.size == 0 || path.size == 0) {
        return ""
    }
    let f = embeddedConfigForOhos(before)
    if (!f.changed) {
        return ""
    }
    return f.text
}

/** 收集 `srcDir` 下所有含 `needle` 的 .rs（按扫描顺序；024 要在候选里挑"真能改"的那份） */
public func rsFilesContaining(srcDir: String, needle: String): ArrayList<String> {
    let hits = ArrayList<String>()
    if (!exists(Path(srcDir))) {
        return hits
    }
    let files = ArrayList<String>()
    collectRsInto(srcDir, files, 0)
    for (f in files) {
        var text = ""
        try {
            text = String.fromUtf8(File.readFrom(f))
        } catch (e: Exception) {
            continue
        }
        if (text.contains(needle)) {
            hits.add(f)
        }
    }
    return hits
}

public func firstRsFileContaining(srcDir: String, needle: String): String {
    if (!exists(Path(srcDir))) {
        return ""
    }
    let files = ArrayList<String>()
    collectRsInto(srcDir, files, 0)
    for (f in files) {
        var text = ""
        try {
            text = String.fromUtf8(File.readFrom(f))
        } catch (e: Exception) {
            continue
        }
        if (text.contains(needle)) {
            return f
        }
    }
    return ""
}

/** 读文件文本；失败返回空串 */
func readFixTextOf(path: String): String {
    try {
        return String.fromUtf8(File.readFrom(path))
    } catch (e: Exception) {
        return ""
    }
}

func fillOutcomeOf(o: RuleOutcome, path: String, anchor: String, fix: RustFix, what: String): RuleOutcome {
    o.tier = T_AUTO
    if (path.size == 0) {
        o.note = "没找到含 `${anchor}` 的 .rs 文件——${what}不适用"
        return o
    }
    let text = readFixTextOf(path)
    if (text.size == 0) {
        o.note = "读 ${path} 失败——跳过"
        return o
    }
    o.note = "${path}：${fix.note}"
    o.applied = fix.changed
    o.before = if (fix.changed) { text } else { "" }
    o.after = if (fix.changed) { fix.text } else { "" }
    return o
}

/** R2-PORT-022 的产出：在 srcDir 里找注册 http 插件的那份 .rs 并就地改写 */
public func httpPluginOutcome(srcDir: String): RuleOutcome {
    let path = firstRsFileContaining(srcDir, "tauri_plugin_http::init()")
    var text = if (path.size > 0) { readFixTextOf(path) } else { "" }
    var fix = desktopOnlyPluginCall(text, "tauri_plugin_http::init()", HTTP_PLUGIN_MARKER, "init 返回 EPERM")
    // 同一个插件链里常常还有 dialog：鸿蒙上 rfd 没有可用后端（GTK/D-Bus 都没有），
    // 依赖已由 R2-PORT-025 移出 not-ohos 段 ⇒ 注册也必须门控，否则鸿蒙侧根本找不到这个 crate。
    if (fix.text.contains("tauri_plugin_dialog::init()")) {
        let f2 = desktopOnlyPluginCall(fix.text, "tauri_plugin_dialog::init()",
            "${HTTP_PLUGIN_MARKER}（dialog）", "rfd 没有可用后端（GTK/D-Bus 都没有）")
        if (f2.changed) {
            f2.text = f2.text
            fix = RustFix()
            fix.changed = true
            fix.text = f2.text
            fix.note = "http 插件门控 + dialog 注册门控（rfd 在鸿蒙无后端；依赖由 025 移出）"
        }
    }
    return fillOutcomeOf(RuleOutcome(HTTP_PLUGIN_RULE_ID, false, "", "", ""), path,
        "tauri_plugin_http::init()", fix, "桌面专属插件门控")
}

/** R2-PORT-023 的产出：在 srcDir 里找日志插件的 target 列表并就地改写 */
public func logTargetOutcome(srcDir: String): RuleOutcome {
    let path = firstRsFileContaining(srcDir, "TargetKind::LogDir")
    let text = if (path.size > 0) { readFixTextOf(path) } else { "" }
    return fillOutcomeOf(RuleOutcome(LOG_TARGET_RULE_ID, false, "", "", ""), path,
        "TargetKind::LogDir", sandboxLogTarget(text), "日志目标分流")
}

/** R2-PORT-024 的产出：在 srcDir 里找调用 resource_dir() 的那份 .rs 并就地改写 */
/**
 * 024 会选中的目标文件（**与 `resDirConfigOutcome` 同一判据**：候选中第一个纯函数真能改的）。
 *
 * 为什么单独暴露：写回侧（命令层）要按同一个文件落盘，不能各用一套"第一份含 resource_dir()"，
 * 否则会出现"判据说改 A、实际写了 B"（§4-33 成对路径同族）。
 */
public func resDirConfigTargetOf(srcDir: String): String {
    for (p in rsFilesContaining(srcDir, "resource_dir()")) {
        if (embeddedConfigForOhos(readFixTextOf(p)).changed) {
            return p
        }
    }
    return ""
}

public func resDirConfigOutcome(srcDir: String): RuleOutcome {
    // 端到端跑出来的坑（2026-12-06，干净 HuLa）：`resource_dir()` 可能出现在**多份**文件里
    // （配置加载的 configuration.rs，以及 markdown_command.rs 之类顺手用一下的地方），
    // 若只取"第一份含 resource_dir() 的文件"，就会停在一份**没有 android 分支 cfg** 的代码上、
    // 判成"需人工"而漏掉真正的配置加载处。⇒ 候选里挑**第一个纯函数真能改**的那份。
    let candidates = rsFilesContaining(srcDir, "resource_dir()")
    if (candidates.size == 0) {
        let o = RuleOutcome(RESDIR_CONFIG_RULE_ID, false, "", "", "")
        o.tier = T_AUTO
        o.note = "没找到含 `resource_dir()` 的 .rs 文件——配置内嵌不适用"
        return o
    }
    var firstNote = ""
    for (p in candidates) {
        let fix = embeddedConfigForOhos(readFixTextOf(p))
        if (fix.changed) {
            return fillOutcomeOf(RuleOutcome(RESDIR_CONFIG_RULE_ID, false, "", "", ""), p,
                "resource_dir()", fix, "配置内嵌")
        }
        if (firstNote.size == 0) {
            firstNote = "${p}：${fix.note}"
        }
    }
    let o = RuleOutcome(RESDIR_CONFIG_RULE_ID, false, "", "", "")
    o.tier = T_AUTO
    o.note = "候选中没有可内嵌化的文件（最靠前的一份）：${firstNote}"
    return o
}

// ===== R2-PORT-026：按 Cargo.toml 声明段判断，门控"鸿蒙不编的 crate"的注册点 =====

/**
 * R2-PORT-026（2026-12-06 干净 HuLa 端到端实测）。
 *
 * 现场：`port --apply` 之后交叉编译报 4 处
 * `cannot find module or crate tauri_plugin_mic_recorder / safe_area_insets / hula / barcode_scanner`
 * ——这些 crate 在 `Cargo.toml` 里**只**声明给非鸿蒙（`not(target_env = "ohos")` 段或
 * `any(target_os = "android", target_os = "ios")` 段），但注册点写在
 * `common/init.rs` / `mobiles/init.rs` 里无条件执行；更隐蔽的是 `#[cfg(mobile)]`
 * 那一块——**鸿蒙的 `mobile` 也是 `true`**，所以整块照样被编进来。
 *
 * 判据（`unavailableCratesOf`）：某 crate 只出现在"排除了 ohos"的段里、且没出现在任何
 * 对 ohos 生效的段（`[dependencies]` / `[target.'cfg(target_env = "ohos")'…]` 等）里。
 */
public let PLUGIN_REGS_RULE_ID: String = "R2-PORT-026"
public let PLUGIN_REGS_MARKER: String = "lingqu: R2-PORT-026"

func addUniqueOf(list: ArrayList<String>, v: String): Unit {
    if (!list.contains(v)) {
        list.add(v)
    }
}

/** 段头对 OHOS 是否生效（依赖段才算；target 段要看 cfg 有没有排除 ohos） */
func sectionActiveForOhos(header: String): Bool {
    let h = header.replace("\\\"", "\"")
    if (!h.startsWith("[target")) {
        return h.contains("dependencies")
    }
    if (h.contains("not(target_env = \"ohos\")")) {
        return false
    }
    if (h.contains("target_env = \"ohos\"")) {
        return true
    }
    if (h.contains("target_os = \"android\"") || h.contains("target_os = \"ios\"")) {
        return false
    }
    if (h.contains("target_os = \"windows\"") || h.contains("target_os = \"macos\"")) {
        return false
    }
    return true
}

/** 依赖行取 crate 名（`foo = "1"` → `foo`）；注释/空行/段头/点路径键返回空串 */
func crateNameOfLine(line: String): String {
    let t = line.trimAscii()
    if (t.size == 0 || t.startsWith("#") || t.startsWith("[")) {
        return ""
    }
    var i: Int64 = 0
    while (i < t.size) {
        let c = t[i]
        if (c == 61 || c == 32 || c == 9) {
            break
        }
        i += 1
    }
    let name = t[0..i]
    if (name.contains(".")) {
        return ""
    }
    return name
}

/** 纯函数：`Cargo.toml` 里"鸿蒙编不进来"的 crate 名（dash 形式） */
public func unavailableCratesOf(tomlText: String): ArrayList<String> {
    let active = ArrayList<String>()
    let inactive = ArrayList<String>()
    var ohosActive = true
    for (line in fixLinesOf(tomlText)) {
        let t = line.trimAscii()
        if (t.startsWith("[")) {
            ohosActive = sectionActiveForOhos(t)
            continue
        }
        let name = crateNameOfLine(line)
        if (name.size == 0) {
            continue
        }
        if (ohosActive) {
            addUniqueOf(active, name)
        } else {
            addUniqueOf(inactive, name)
        }
    }
    let out = ArrayList<String>()
    for (n in inactive) {
        if (!active.contains(n)) {
            out.add(n)
        }
    }
    return out
}

/** crate 名 → Rust 模块路径（`tauri-plugin-hula` → `tauri_plugin_hula`） */
func crateModuleOf(name: String): String {
    return name.replace("-", "_")
}

/** 往前 10 行里有没有已排除 ohos 的 cfg（有就别再动，避免重复门控） */
func alreadyGatedBeforeOf(lines: ArrayList<String>, idx: Int64): Bool {
    var i = if (idx > 10) { idx - 10 } else { 0 }
    while (i < idx) {
        let t = lines[i].trimAscii()
        if (t.startsWith("#[cfg(") && t.contains("not(target_env = \"ohos\")")) {
            return true
        }
        i += 1
    }
    return false
}

/**
 * 纯函数：门控"鸿蒙不编的 crate"的注册点（幂等）。只认两种真实形状：
 *
 * A. 链上**以 `;` 结尾**的一行：`.plugin(tauri_plugin_mic_recorder::init());`
 *    ⇒ 改成 `;`（保住语句结束）+ 补 `#[cfg(not(target_env = "ohos"))] let builder = builder.plugin(…)`
 * B. `#[cfg(mobile)]` 属性后面 8 行内出现这些 `.plugin(...)`
 *    ⇒ 属性改成 `#[cfg(all(mobile, not(target_env = "ohos")))]`（鸿蒙 `mobile` 也是 true）
 *
 * 其它形状（链中间的元素、接收者不是 `builder`）**不动**，留给 guide。
 */
public func gateUnavailablePluginRegsOf(text: String, crates: ArrayList<String>): RustFix {
    let fix = RustFix()
    fix.text = text
    if (crates.size == 0) {
        fix.note = "Cargo.toml 里没有'仅非鸿蒙声明'的 crate——不适用"
        return fix
    }
    let lines = fixLinesOf(text)
    var hitA: Int64 = 0
    var hitB: Int64 = 0
    var i: Int64 = 0
    while (i < Int64(lines.size)) {
        if (lines[i].trimAscii() == "#[cfg(mobile)]" && !lines[i].contains(PLUGIN_REGS_MARKER)) {
            var j = i + 1
            var found = false
            while (j < Int64(lines.size) && j <= i + 8) {
                for (c in crates) {
                    if (lines[j].contains(".plugin(${crateModuleOf(c)}::init())")) {
                        found = true
                        break
                    }
                }
                if (found) {
                    break
                }
                j += 1
            }
            if (found) {
                let indent = fixIndentTextOf(lines[i])
                lines[i] = "${indent}#[cfg(all(mobile, not(target_env = \"ohos\")))]   // ${PLUGIN_REGS_MARKER}（原 #[cfg(mobile)]：鸿蒙 mobile 也是 true）"
                hitB += 1
            }
        }
        i += 1
    }
    let out = ArrayList<String>()
    i = 0
    while (i < Int64(lines.size)) {
        var done = false
        let t = lines[i].trimAscii()
        if (t.startsWith(".plugin(") && t.endsWith(";") && !alreadyGatedBeforeOf(lines, i)) {
            for (c in crates) {
                let pat = ".plugin(${crateModuleOf(c)}::init())"
                if (t.contains(pat) && !t.contains(PLUGIN_REGS_MARKER)) {
                    let indent = fixIndentTextOf(lines[i])
                    out.add("${indent};   // ${PLUGIN_REGS_MARKER} 原 ${t}")
                    out.add("")
                    out.add("${indent}// ${PLUGIN_REGS_MARKER}：${c} 只声明给非鸿蒙（Cargo.toml 里在排除 ohos 的段）")
                    out.add("${indent}#[cfg(not(target_env = \"ohos\"))]")
                    out.add("${indent}let builder = builder.plugin(${crateModuleOf(c)}::init());")
                    hitA += 1
                    done = true
                    break
                }
            }
        }
        if (!done) {
            out.add(lines[i])
        }
        i += 1
    }
    if (hitA + hitB == 0) {
        fix.note = "有'仅非鸿蒙'的 crate，但没找到可门控的注册点（形状不符或已门控）——需人工看"
        return fix
    }
    fix.changed = true
    fix.text = joinLines(out.toArray())
    fix.note = "门控鸿蒙不编的 crate 注册点：cfg(mobile) 属性 ${hitB} 处、链上单行 ${hitA} 处"
    return fix
}

/** 收集 `srcDir` 下所有含"某个不可用 crate 注册点"的 .rs（可能不止一份：common/ 与 mobiles/） */
public func pluginRegsTargetsOf(srcDir: String, crates: ArrayList<String>): ArrayList<String> {
    let seen = ArrayList<String>()
    for (c in crates) {
        for (p in rsFilesContaining(srcDir, ".plugin(${crateModuleOf(c)}::init())")) {
            if (!seen.contains(p)) {
                seen.add(p)
            }
        }
    }
    return seen
}

/** 026 的产出（只报第一份文件；命令层按 `pluginRegsTargetsOf` 逐份写回） */
public func pluginRegsOutcome(srcDir: String, tomlText: String): RuleOutcome {
    let crates = unavailableCratesOf(tomlText)
    var o = RuleOutcome(PLUGIN_REGS_RULE_ID, false, "", "", "")
    o.tier = T_AUTO
    if (crates.size == 0) {
        o.note = "Cargo.toml 里没有'仅非鸿蒙声明'的 crate——不适用"
        return o
    }
    let targets = pluginRegsTargetsOf(srcDir, crates)
    if (targets.size == 0) {
        o.note = "有 ${crates.size} 个仅非鸿蒙的 crate，但 src 里没有它们的注册点——不适用"
        return o
    }
    let path = targets[0]
    let fix = gateUnavailablePluginRegsOf(readFixTextOf(path), crates)
    o.note = "${path}：${fix.note}（共 ${targets.size} 份文件含这类注册点）"
    o.applied = fix.changed
    o.before = if (fix.changed) { readFixTextOf(path) } else { "" }
    o.after = if (fix.changed) { fix.text } else { "" }
    return o
}

/** 026 的写回版本（按当前内容重算，理由同 `reapplyHttpPluginOf`） */
public func reapplyPluginRegsOf(path: String, crates: ArrayList<String>): String {
    let before = readFixTextOf(path)
    if (before.size == 0 || path.size == 0) {
        return ""
    }
    let f = gateUnavailablePluginRegsOf(before, crates)
    if (!f.changed) {
        return ""
    }
    return f.text
}
