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

/**
 * 段头对 OHOS 是否生效（依赖段才算；target 段要看 cfg 有没有排除 ohos）。
 *
 * 0.39.211 修（note-gen 实测）：**判断顺序不能反**。`cfg(not(any(target_os = "android",
 * target_os = "ios", target_env = "ohos")))` 里也含 `target_env = "ohos"` 这个子串，
 * 旧实现先查子串就把它判成"对鸿蒙生效" ⇒ `unavailableCratesOf` 看不到"鸿蒙不编的 crate"，
 * 于是 026 拿不到清单、025 的 capabilities 门控也被跳过（tauri-build 随后报
 * `Permission dialog:default not found`）。现在先认两种"排除鸿蒙"的写法。
 */
public func sectionActiveForOhos(header: String): Bool {
    let h = header.replace("\\\"", "\"")
    if (!h.startsWith("[target")) {
        return h.contains("dependencies")
    }
    if (h.contains("not(target_env = \"ohos\")")) {
        return false
    }
    if (h.contains("not(any(") && h.contains("ohos")) {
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

/** 026 的产出（注册点 + 平台分支加宽两件事都算；命令层按两个目标清单逐份写回） */
public func pluginRegsOutcome(srcDir: String, tomlText: String): RuleOutcome {
    let crates = unavailableCratesOf(tomlText)
    var o = RuleOutcome(PLUGIN_REGS_RULE_ID, false, "", "", "")
    o.tier = T_AUTO
    if (crates.size == 0) {
        o.note = "Cargo.toml 里没有'仅非鸿蒙声明'的 crate——不适用"
        return o
    }
    var notes = ArrayList<String>()
    var applied = false

    // ① 注册点（`.plugin(…)` / `#[cfg(mobile)]` 块）
    let regTargets = pluginRegsTargetsOf(srcDir, crates)
    if (regTargets.size == 0) {
        notes.add("注册点：src 里没有这些 crate 的 .plugin(…) 注册点")
    } else {
        let path = regTargets[0]
        let fix = gateUnavailablePluginRegsOf(readFixTextOf(path), crates)
        notes.add("注册点：${path}：${fix.note}（共 ${regTargets.size} 份文件）")
        if (fix.changed) {
            o.before = readFixTextOf(path)
            o.after = fix.text
            applied = true
        }
    }

    // ② 平台分支加宽（0.39.209）：`not(any(android, ios))` / `any(android, ios)` 成对加 ohos
    let usage = desktopCrateUsageFilesOf(srcDir, crates)
    var widened: Int64 = 0
    var blocked: Int64 = 0
    for (p in usage) {
        let f = widenMobileCfgPairsOf(readFixTextOf(p))
        if (f.changed) {
            widened += 1
        } else if (f.note.contains("需人工")) {
            blocked += 1
        }
    }
    if (usage.size == 0) {
        notes.add("平台分支：没有引用这些 crate 的 .rs")
    } else {
        notes.add("平台分支：${widened} 份可加宽" + (if (blocked > 0) { "，${blocked} 份只有桌面分支需人工" } else { "" }))
    }
    if (widened > 0) {
        applied = true
    }

    var note = ""
    for (i in 0..notes.size) {
        if (i > 0) {
            note += "；"
        }
        note += notes[i]
    }
    o.note = note
    o.applied = applied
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

// ===== R2-PORT-026 扩展（0.39.209）：桌面 crate 的**平台分支**自动加宽 =====

/**
 * 纯函数：把一行 `#[cfg(any(…))]` 补成 `any(…, target_env = "ohos")`。
 *
 * 与 `addOhosToNotAnyOf` 分工：那个处理 `not(any(…))`（桌面分支），这个处理裸 `any(…)`
 * （移动分支）。括号必须**配对**扫描——cfg 里常嵌套 `all(any(…), …)`。
 */
public func addOhosToAnyOf(line: String): String {
    if (line.contains("target_env")) {
        return line
    }
    let key = "any("
    var idx: Int64 = -1
    match (line.indexOf(key)) {
        case Some(v) => idx = v
        case None => ()
    }
    // 跳过 `not(any(`：那是桌面分支，交给 addOhosToNotAnyOf
    while (idx >= 0 && idx >= 4 && line[idx - 4..idx] == "not(") {
        let restStart = idx + Int64(key.size)
        var next: Int64 = -1
        match (line[restStart..].indexOf(key)) {
            case Some(v) => next = restStart + v
            case None => ()
        }
        idx = next
    }
    if (idx < 0) {
        return line
    }
    let bs = line.toArray()
    var depth: Int64 = 0
    var close: Int64 = -1
    var i = idx + Int64(key.size) - 1
    while (i < Int64(bs.size)) {
        if (bs[i] == 40) {
            depth += 1
        } else if (bs[i] == 41) {
            depth -= 1
            if (depth == 0) {
                close = i
                break
            }
        }
        i += 1
    }
    if (close < 0) {
        return line
    }
    return line[0..close] + ", target_env = \"ohos\"" + line[close..]
}

/**
 * 纯函数（0.39.209，note-gen 实测那 12 处）：把 Rust 源码里**成对**的 android/ios 平台分支
 * 一起加宽到 ohos：`#[cfg(not(any(… android … ios …)))]` 与 `#[cfg(any(… android … ios …))]`。
 *
 * 为什么必须成对：只加宽桌面分支而不加宽移动分支，OHOS 上会出现"函数整个不存在"的 E0425/E0433。
 * 所以**没有对应移动分支时不动**，如实报"需人工"。
 * 幂等：已含 `target_env` 的行不重复处理。
 */
public func widenMobileCfgPairsOf(text: String): RustFix {
    let fix = RustFix()
    fix.text = text
    if (!text.contains("#[cfg(")) {
        fix.note = "没有 #[cfg(...)]——不适用"
        return fix
    }
    let lines = fixLinesOf(text)
    var deskPending: Int64 = 0
    var mobPending: Int64 = 0
    var mobDone: Int64 = 0
    var deskDone: Int64 = 0
    for (l in lines) {
        let t = l.trimAscii()
        if (!t.startsWith("#[cfg(") || !t.contains("android") || !t.contains("ios")) {
            continue
        }
        let isDesk = t.contains("not(any(")
        if (t.contains("target_env")) {
            if (isDesk) {
                deskDone += 1
            } else {
                mobDone += 1
            }
            continue
        }
        if (isDesk) {
            deskPending += 1
        } else if (t.startsWith("#[cfg(any(")) {
            mobPending += 1
        }
    }
    if (deskPending == 0) {
        fix.note = "没有待加宽的桌面分支（已加宽或不存在）——跳过"
        return fix
    }
    if (mobPending == 0 && mobDone == 0) {
        fix.note = "只有桌面分支、没有对应的移动分支 ⇒ 加宽后 OHOS 会缺定义，需人工处理"
        return fix
    }
    let out = ArrayList<String>()
    var desk: Int64 = 0
    var mob: Int64 = 0
    for (l in lines) {
        let t = l.trimAscii()
        if (t.startsWith("#[cfg(") && t.contains("android") && t.contains("ios") && !t.contains("target_env")) {
            if (t.contains("not(any(")) {
                let w = addOhosToNotAnyOf(l)
                if (w != l) {
                    out.add(w)
                    desk += 1
                    continue
                }
            } else if (t.startsWith("#[cfg(any(")) {
                let w = addOhosToAnyOf(l)
                if (w != l) {
                    out.add(w)
                    mob += 1
                    continue
                }
            }
        }
        out.add(l)
    }
    if (desk + mob == 0) {
        fix.note = "平台分支形状不符（未能安全改写）——需人工"
        return fix
    }
    fix.changed = true
    fix.text = joinLines(out.toArray())
    fix.note = "平台分支加宽到 ohos：桌面分支 ${desk} 处、移动分支 ${mob} 处"
    return fix
}

/** 收集 `srcDir` 下引用了"鸿蒙编不进来的 crate"的 .rs（`use x::` 或 `x::` 形态） */
public func desktopCrateUsageFilesOf(srcDir: String, crates: ArrayList<String>): ArrayList<String> {
    let hits = ArrayList<String>()
    if (!exists(Path(srcDir)) || crates.size == 0) {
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
        for (c in crates) {
            if (text.contains("${crateModuleOf(c)}::")) {
                hits.add(f)
                break
            }
        }
    }
    return hits
}

/** 026 扩展的写回版本（按当前内容重算） */
public func reapplyMobileCfgWidenOf(path: String): String {
    let before = readFixTextOf(path)
    if (before.size == 0 || path.size == 0) {
        return ""
    }
    let f = widenMobileCfgPairsOf(before)
    if (!f.changed) {
        return ""
    }
    return f.text
}

// ===== R2-PORT-025 扩展（0.39.209）：capabilities 权限随插件一起门控 =====

/**
 * 纯函数：这份 capability 是否声明了 `platforms`（没有 = 对所有平台生效，含鸿蒙）。
 *
 * 为什么必须看它：`R2-PORT-025` 把 `tauri-plugin-dialog` 移出鸿蒙依赖后，
 * `capabilities/default.json` 里那句 `dialog:default` 仍会要求一个"鸿蒙上根本没编译进来"的插件，
 * tauri-build 直接失败：`Permission dialog:default not found`（note-gen 2026-12-07 实测）。
 */
public func capabilityHasPlatformsOf(text: String): Bool {
    return text.contains("\"platforms\"")
}

/** 纯函数：有 platforms 且**不含** openHarmony ⇒ 这份 capability 不作用于鸿蒙（可安全承载桌面权限） */
public func capabilityPlatformsExcludeOhosOf(text: String): Bool {
    if (!capabilityHasPlatformsOf(text)) {
        return false
    }
    return !text.contains("openHarmony")
}

/**
 * 纯函数：从 capability JSON 里摘掉某插件前缀的权限条目（**只认单行字符串形态**）。
 *
 * 返回 `(新文本, 被摘下的条目)`；条目保持带引号形态，便于原样搬到桌面 capability。
 * 摘掉后若变成"数组最后一个元素仍带逗号"，把那个逗号也去掉——JSON 不允许尾逗号。
 */
public func stripPluginPermsOf(text: String, plugin: String): (String, ArrayList<String>) {
    let prefix = "\"${plugin}:"
    let kept = ArrayList<String>()
    let moved = ArrayList<String>()
    for (l in text.replace("\r\n", "\n").split("\n", -1)) {
        let t = l.trimAscii()
        if (t.startsWith(prefix)) {
            var entry = t
            if (entry.endsWith(",")) {
                entry = entry[0..Int64(entry.size) - 1]
            }
            if (entry.endsWith("\"")) {
                moved.add(entry)
                continue
            }
        }
        kept.add(l)
    }
    if (moved.size == 0) {
        return (text, moved)
    }
    // 尾逗号修正：找 `]` 行，把上一条非空行末尾的逗号去掉
    for (i in 1..kept.size) {
        let t = kept[i].trimAscii()
        if (!t.startsWith("]")) {
            continue
        }
        var j = i - 1
        while (j >= 0 && kept[j].trimAscii().size == 0) {
            j -= 1
        }
        if (j >= 0 && kept[j].trimAscii().endsWith(",")) {
            // 只去掉末尾那个逗号，保留缩进（整行 trim 会把格式改得很乱）
            let raw = kept[j]
            let t2 = raw.trimAscii()
            kept[j] = fixIndentTextOf(raw) + t2[0..Int64(t2.size) - 1]
        }
    }
    return (preserveNewlinesOf(text, joinLines(kept.toArray())), moved)
}

/**
 * 纯函数：把 `joined`（一律 `\n`）还原成 `origin` 的行尾风格。
 *
 * 为什么必须做：`stripPluginPermsOf` / `appendPermsToCapabilityOf` 都是"拆行 → 改 → join"，
 * 一律用 `\n` 拼回会把 CRLF 工程的整份文件行尾改掉（0.39.212 实测：capabilities/default.json
 * 摘掉一行后整份 CRLF→LF，diff 变成全文件重写，人根本看不出真正改了什么）。
 */
public func preserveNewlinesOf(origin: String, joined: String): String {
    if (origin.contains("\r\n")) {
        return joined.replace("\n", "\r\n")
    }
    return joined
}

/**
 * 纯函数：把权限条目追加进 capability 的 `permissions` 数组（插在 `"permissions": [` 之后）。
 * 找不到这个键就原样返回（调用方据此判定"形状不符、别乱写"）。
 */
public func appendPermsToCapabilityOf(text: String, perms: ArrayList<String>): String {
    if (perms.size == 0) {
        return text
    }
    let lines = fixLinesOf(text)
    var at: Int64 = -1
    var indent = "    "
    for (i in 0..lines.size) {
        let t = lines[i].trimAscii()
        if (t.startsWith("\"permissions\"") && t.contains("[")) {
            at = i
            indent = fixIndentTextOf(lines[i]) + "  "
            break
        }
    }
    if (at < 0) {
        return text
    }
    let out = ArrayList<String>()
    for (i in 0..lines.size) {
        out.add(lines[i])
        if (i == at) {
            for (p in perms) {
                out.add("${indent}${p},")
            }
        }
    }
    return preserveNewlinesOf(text, joinLines(out.toArray()))
}

/** 收集 `src-tauri/capabilities` 下的全部 json（目录是扁平的，不递归） */
public func capabilityJsonFilesOf(srcTauriDir: String): ArrayList<String> {
    let out = ArrayList<String>()
    let dir = "${srcTauriDir}/capabilities"
    if (!exists(Path(dir))) {
        return out
    }
    var entries: Array<FileInfo> = []
    try {
        entries = Directory.readFrom(dir)
    } catch (e: Exception) {
        return out
    }
    for (f in entries) {
        if (f.isDirectory() || !f.name.endsWith(".json")) {
            continue
        }
        out.add("${dir}/${f.name}")
    }
    return out
}

// ===== R2-PORT-025 扩展（0.39.212）：搬权限时**作用域不能变窄** =====
//
// 现场（note-gen 2026-12-08 干净源复验）：`default.json`（无 `platforms`，作用域
// `webviews: [main, screenshot, pdf-print-*, editor-*]`）里的 `dialog:default` 被搬到
// `desktop-screenshot.json`——后者 `platforms` 排除鸿蒙没错，但 `windows` 只有
// `desktop-screenshot-*` ⇒ **主窗口/编辑窗在桌面上静默失去 dialog 权限**。
// 只看 `platforms` 不够：桌面专属 capability 还必须**覆盖来源的作用域**，否则就是静默改行为。

/** 纯函数：取某个键后面那段 `[...]` 的原文（含方括号）；找不到/形状不符返回空串 */
func arrayTextAfterKeyOf(text: String, key: String): String {
    let at = indexOfOr(text, "\"${key}\"")
    if (at < 0) {
        return ""
    }
    let bytes = text.toArray()
    let end = Int64(bytes.size)
    var open: Int64 = -1
    var i = at + Int64(key.size) + 2
    while (i < end) {
        if (bytes[i] == 91) {
            open = i
            break
        }
        // 先遇到 `{` 说明这个键的值不是数组（形状不符，别乱猜）
        if (bytes[i] == 123) {
            return ""
        }
        i += 1
    }
    if (open < 0) {
        return ""
    }
    var depth: Int64 = 0
    var j = open
    while (j < end) {
        if (bytes[j] == 91) {
            depth += 1
        } else if (bytes[j] == 93) {
            depth -= 1
            if (depth == 0) {
                return text[open..j + 1]
            }
        }
        j += 1
    }
    return ""
}

/** 纯函数：从一个 `[...]` 原文里取出全部字符串条目（只认双引号形态，不解析嵌套对象） */
public func stringEntriesOfArrayTextOf(arr: String): ArrayList<String> {
    let out = ArrayList<String>()
    let bytes = arr.toArray()
    let end = Int64(bytes.size)
    var inStr = false
    var start: Int64 = 0
    var i: Int64 = 0
    while (i < end) {
        if (bytes[i] == 34) {
            if (!inStr) {
                inStr = true
                start = i + 1
            } else {
                inStr = false
                out.add(arr[start..i])
            }
        }
        i += 1
    }
    return out
}

/**
 * 纯函数：capability 的窗口作用域条目（`windows` / `webviews` 两个键都认，取并集）。
 *
 * **空列表 = 没有作用域限制 = 作用于该平台的全部窗口**，这一点在比覆盖面时必须区别对待。
 */
public func capabilityScopeEntriesOf(text: String): ArrayList<String> {
    let out = ArrayList<String>()
    for (key in ["webviews", "windows"]) {
        let arr = arrayTextAfterKeyOf(text, key)
        if (arr.size == 0) {
            continue
        }
        for (e in stringEntriesOfArrayTextOf(arr)) {
            if (!out.contains(e)) {
                out.add(e)
            }
        }
    }
    return out
}

/** 纯函数：作用域条目匹配（`*` 匹配全部；`editor-*` 匹配 `editor-1`；其余要求全等） */
public func scopeEntryMatchesOf(pattern: String, name: String): Bool {
    if (pattern == name || pattern == "*") {
        return true
    }
    if (pattern.endsWith("*")) {
        let head = pattern[0..Int64(pattern.size) - 1]
        return name.startsWith(head)
    }
    return false
}

/**
 * 纯函数：桌面 capability 的作用域是否**覆盖**来源 capability（覆盖仍可能更宽，那没问题）。
 *
 * 判据：桌面那份没有作用域限制 ⇒ 覆盖一切；来源没有作用域限制 ⇒ 桌面那份必须也没有；
 * 其余要求来源的每个条目都被桌面某条匹配上。**覆盖不上就不许把权限搬过去**（否则窄了）。
 */
public func capabilityScopeCoversOf(deskText: String, srcText: String): Bool {
    let desk = capabilityScopeEntriesOf(deskText)
    let src = capabilityScopeEntriesOf(srcText)
    if (desk.size == 0) {
        return true
    }
    if (src.size == 0) {
        return false
    }
    for (s in src) {
        var hit = false
        for (d in desk) {
            if (scopeEntryMatchesOf(d, s)) {
                hit = true
                break
            }
        }
        if (!hit) {
            return false
        }
    }
    return true
}

/** 纯函数：capability 的 `identifier`（找不到返回空串） */
public func capabilityIdentifierOf(text: String): String {
    let at = indexOfOr(text, "\"identifier\"")
    if (at < 0) {
        return ""
    }
    let rest = text[at..]
    let colon = indexOfOr(rest, ":")
    if (colon < 0) {
        return ""
    }
    let tail = rest[colon + 1..]
    let q1 = indexOfOr(tail, "\"")
    if (q1 < 0) {
        return ""
    }
    let body = tail[q1 + 1..]
    let q2 = indexOfOr(body, "\"")
    if (q2 < 0) {
        return ""
    }
    return body[0..q2]
}

/**
 * 纯函数：capability 文件全名 → 可做标识符的片段（`default.json` → `default`）。
 *
 * 逐字节攒 `ArrayList<Byte>` 再整体解一次（§4-116）：直接 `"${b}"` 插值会把字节**按十进制**打印（§4-62），
 * 得到 `100101102…` 那种数字串。只留 `[A-Za-z0-9]`，其余一律 `-`。
 */
public func capabilityFileBaseOf(path: String): String {
    var seg = path
    if (let Some(i) <- seg.lastIndexOf("/")) {
        seg = seg[i + 1..]
    }
    if (let Some(i) <- seg.lastIndexOf("\\")) {
        seg = seg[i + 1..]
    }
    if (seg.endsWith(".json")) {
        seg = seg[0..Int64(seg.size) - 5]
    }
    let bytes = ArrayList<Byte>()
    for (b in seg.toArray()) {
        let isLower = b >= 97 && b <= 122
        let isUpper = b >= 65 && b <= 90
        let isDigit = b >= 48 && b <= 57
        if (isLower || isUpper || isDigit) {
            bytes.add(b)
        } else {
            bytes.add(45)
        }
    }
    return String.fromUtf8(bytes.toArray())
}

/**
 * 纯函数：生成「只对桌面生效、作用域与原 capability 完全一致」的 capability 文本。
 *
 * 为什么新建而不是塞进现有桌面 capability：note-gen 2026-12-08 复验——现有那两份桌面
 * capability 的作用域都比来源窄（`desktop-screenshot-*` / `main`），塞进去等于把
 * `main` / `screenshot` / `pdf-print-*` / `editor-*` 这些窗口的 dialog 权限**静默缩小**。
 * 新建一份原样复制作用域（连 `webviews`/`windows` 键名与数组原文一起搬），
 * 桌面行为不变、鸿蒙不再申请；鸿蒙侧插件没编译才是真正要解决的那件事。
 */
public func desktopDialogCapabilityTextOf(srcText: String, identifier: String,
    perms: ArrayList<String>): String {
    let lines = ArrayList<String>()
    lines.add("{")
    lines.add("  \"$schema\": \"../gen/schemas/desktop-schema.json\",")
    lines.add("  \"identifier\": \"${identifier}\",")
    lines.add("  \"description\": \"lingqu: R2-PORT-025 —— dialog 权限在桌面上原样保留（鸿蒙侧 tauri-plugin-dialog 未编译；作用域复制自无 platforms 的 capability）\",")
    lines.add("  \"platforms\": [\"macOS\", \"windows\", \"linux\"],")
    for (key in ["webviews", "windows"]) {
        let arr = arrayTextAfterKeyOf(srcText, key)
        if (arr.size == 0) {
            continue
        }
        lines.add("  \"${key}\": ${arr},")
    }
    lines.add("  \"permissions\": [")
    for (i in 0..perms.size) {
        if (i + 1 < perms.size) {
            lines.add("    ${perms[i]},")
        } else {
            lines.add("    ${perms[i]}")
        }
    }
    lines.add("  ]")
    lines.add("}")
    return joinLines(lines)
}
