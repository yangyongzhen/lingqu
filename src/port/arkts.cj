package lingqu.port

import std.collection.*
import std.fs.*

/**
 * 规则 R2-PORT-021：ArkTS `EntryAbility.onWindowStageCreate` 里、`super.onWindowStageCreate(...)`
 * **之前**调 `window.getUIContext()` ⇒ 鸿蒙上整窗黑屏且不崩、无日志。
 *
 * 实证（2026-12-06，HuLa 真机）：
 *   - 现象：应用起来 0.5 s 后不是崩，而是**纯黑**（截图只有底部手势条），hilog 里
 *     `WMSLayout ... uiContent is nullptr`，`OnPageEnd` 全量 0；
 *   - 根因：`getUIContext()` 在 `mode: 'webview'` 下抛异常，而 `onWindowStageCreate` 是 `async`
 *     ⇒ 异常被吞（**不崩、不打日志**）⇒ 下面那句 `super.onWindowStageCreate(windowStage)`
 *     永远执行不到 ⇒ `loadContent` 从未调用 ⇒ 黑屏；
 *   - 处置：删掉该行（绝大多数工程里 `uiCtx` 根本没被用到）。删掉后同一份代码立刻渲染出首页。
 *
 * 纪律：
 *   ① 只动 `super.onWindowStageCreate(` **之前**、且含 `getUIContext()` 的行——`super` 之后再取
 *      UIContext（做 toast/dialog 之类）是合法的，不许误伤；
 *   ② 幂等：行尾带 `lingqu: R2-PORT-021` 标记就跳过；
 *   ③ 不确定就不动：找不到 `super.onWindowStageCreate(` 或找不到函数起点时不改，只说明。
 */

/** 幂等标记（写在被注掉那一行的末尾） */
public let ARKTS_UICONTEXT_MARKER: String = "lingqu: R2-PORT-021"

/** 规则 id（与 diagnose/报告里出现的名字保持一处） */
public let ARKTS_UICONTEXT_RULE_ID: String = "R2-PORT-021"

/** 纯函数产物：整份文件文本 + 是否改动 + 说明 */
public class ArktsFix {
    public var changed: Bool = false
    public var text: String = ""
    public var note: String = ""

    public init() {}
}

/** 从 `from` 往前找最近的、含 `needle` 的行号（找不到返回 -1） */
func lastLineIndexBefore(lines: ArrayList<String>, from: Int64, needle: String): Int64 {
    var i = from - 1
    while (i >= 0) {
        if (lines[i].contains(needle)) {
            return i
        }
        i -= 1
    }
    return -1
}

/**
 * 纯函数：注掉 `super.onWindowStageCreate(...)` 之前对 `getUIContext()` 的调用（幂等）。
 *
 * 返回 `changed=false` 表示"不该动"或"已经动过"，`note` 里写明理由。
 */
public func stripUiContextBeforeSuper(text: String): ArktsFix {
    let fix = ArktsFix()
    fix.text = text
    let lines = ArrayList<String>()
    for (l in text.split("\n", -1)) {
        lines.add(l)
    }
    var superIdx: Int64 = -1
    var i: Int64 = 0
    while (i < Int64(lines.size)) {
        if (lines[i].contains("super.onWindowStageCreate(")) {
            superIdx = i
            break
        }
        i += 1
    }
    if (superIdx < 0) {
        fix.note = "没有 `super.onWindowStageCreate(` —— 不是这类 ability 文件，跳过"
        return fix
    }
    let startIdx = lastLineIndexBefore(lines, superIdx, "onWindowStageCreate(")
    if (startIdx < 0) {
        fix.note = "找不到 `onWindowStageCreate(` 的函数起点，不猜，跳过"
        return fix
    }
    var hit: Int64 = 0
    var already: Bool = false
    let out = ArrayList<String>()
    i = 0
    while (i < Int64(lines.size)) {
        let line = lines[i]
        let inRange = (i > startIdx) && (i < superIdx)
        if (inRange && line.contains("getUIContext()")) {
            if (line.contains(ARKTS_UICONTEXT_MARKER)) {
                already = true
                out.add(line)
            } else {
                // 整行注掉：保留原文，方便人核对；标记放行尾，供幂等判断与回滚识别
                out.add("// ${line.trimAscii()}   // ${ARKTS_UICONTEXT_MARKER}")
                hit += 1
            }
        } else {
            out.add(line)
        }
        i += 1
    }
    if (hit == 0) {
        fix.note = if (already) {
            "已注掉 super 之前的 getUIContext()（幂等跳过）"
        } else {
            "super 之前没有 getUIContext() 调用（无需改动）"
        }
        return fix
    }
    fix.changed = true
    fix.text = joinLines(out.toArray())
    fix.note = "注掉 onWindowStageCreate 里 super 之前的 getUIContext() 调用 ${hit} 处" +
        "（它在 webview 模式抛异常，会让 super 执行不到 ⇒ loadContent 不调用 ⇒ 黑屏且不崩）"
    return fix
}

/**
 * R2-PORT-021 的产出（与其它规则同一形状，供 `t2h:port` 汇总）。
 *
 * `after` 是**整份文件的新内容**——命令层命中 `applied=true` 时备份原文件再整份写回。
 */
public func arktsUiContextOutcome(abilityPath: String): RuleOutcome {
    var o = RuleOutcome(ARKTS_UICONTEXT_RULE_ID, false, "", "", "")
    o.tier = T_AUTO
    if (!exists(Path(abilityPath))) {
        o.note = "没有 ${abilityPath}（工程还没生成 ohos 工程）——跳过"
        return o
    }
    var text = ""
    try {
        text = String.fromUtf8(File.readFrom(abilityPath))
    } catch (e: Exception) {
        o.note = "读 ${abilityPath} 失败：${e}"
        return o
    }
    let fix = stripUiContextBeforeSuper(text)
    o.note = fix.note
    o.applied = fix.changed
    o.before = if (fix.changed) { text } else { "" }
    o.after = if (fix.changed) { fix.text } else { "" }
    return o
}

/**
 * R2-PORT-034（0.39.242，只报不写）：`@ohos-rs/ability` 没开 `.domStorageAccess(true)` ⇒
 * ArkWeb 默认不开 DOM storage ⇒ `window.localStorage` 是 `null` ⇒ 前端第一处 `getItem` 就 TypeError
 * ⇒ 真机是**应用自己的错误页**（而 deploy 仍报 `pageLoaded=true`）。
 *
 * 现场（2026-12-24 note-gen 真机）：`entry/oh-package.json5` 版本依赖 `@ohos-rs/ability`、
 * `gen/ohos` 源码树里没有 `domStorageAccess`。任务书有这一节（`## 前端起来了但界面报错`），
 * 但没有任何规则替 agent 把缺位点出来——agent 拿到 verify 的 unknown 去查了 url 而非 DOM storage。
 */
public let DOM_STORAGE_RULE_ID: String = "R2-PORT-034"

/**
 * 纯函数：DOM storage 缺位判定（空串 = 不适用/已补）。
 *
 * 参数：`ohPkgText` = `entry/oh-package.json5` 文本；`domInSource` = 源码树（vendor/自建包）里有没有
 * `domStorageAccess`；`domInOhModules` = 只在 `oh_modules` 里临时改过（`ohpm install` 会覆盖）。
 */
public func domStorageGapNoteOf(ohPkgText: String, domInSource: Bool, domInOhModules: Bool): String {
    if (!ohPkgText.contains("@ohos-rs/ability")) {
        return ""
    }
    if (domInSource) {
        return ""
    }
    var usesFileDep = false
    match (ohPkgText.indexOf("\"@ohos-rs/ability\"")) {
        case Some(at) =>
            let rest = ohPkgText[(at + 19)..]
            var line = rest
            match (rest.indexOf("\n")) {
                case Some(nl) => line = rest[0..nl]
                case None => ()
            }
            if (line.contains("file:")) {
                usesFileDep = true
            }
        case None => ()
    }
    let fix = "把 `@ohos-rs/ability` 的 `DefaultWebview.ets` 的 `Web({...})` 链补 `.domStorageAccess(true)`" +
        "（临时验证可改 `oh_modules` 里那份；要可复现就 vendored 成 `file:` 依赖：放 " +
        "`entry/src/main/ets/vendor/ohos-rs-ability`、改 `entry/oh-package.json5`），再 `hap` + `deploy` 复验"
    if (domInOhModules) {
        return "只在 `oh_modules` 里临时补了 `.domStorageAccess(true)`（`ohpm install` 会覆盖）——${fix}"
    }
    if (usesFileDep) {
        return "`entry/oh-package.json5` 用了 `file:` 依赖 `@ohos-rs/ability`，但 vendored 包里没有 `.domStorageAccess(true)`——${fix}"
    }
    return "`entry/oh-package.json5` 版本依赖 `@ohos-rs/ability`，`gen/ohos` 源码树里没有 `.domStorageAccess(true)` ⇒ " +
        "ArkWeb 默认不开 DOM storage（`window.localStorage` 是 null ⇒ 前端第一处 `getItem` 就 TypeError ⇒ " +
        "真机是**应用自己的错误页**，而 deploy 仍报 pageLoaded=true）——${fix}"
}

/** 目录树下 .ets 文件里是否出现 marker（跳过 oh_modules / build 等大目录；限深度） */
func etsHasMarkerUnder(dir: String, marker: String, depth: Int64): Bool {
    if (depth <= 0) {
        return false
    }
    var entries: Array<FileInfo>
    try {
        entries = Directory.readFrom(Path(dir))
    } catch (e: Exception) {
        return false
    }
    for (info in entries) {
        let name = info.name
        let child = "${dir}/${name}"
        if (info.isDirectory()) {
            if (name == "oh_modules" || name == "node_modules" || name == "build" || name == ".hvigor" || name == "target") {
                continue
            }
            if (etsHasMarkerUnder(child, marker, depth - 1)) {
                return true
            }
            continue
        }
        if (name.endsWith(".ets")) {
            try {
                if (String.fromUtf8(File.readFrom(child)).contains(marker)) {
                    return true
                }
            } catch (e: Exception) {
                let _ = e
            }
        }
    }
    return false
}

/** `oh_modules` 下 `@ohos-rs/ability` 的 DefaultWebview.ets 是否含 domStorageAccess（临时验证的痕迹） */
func ohModulesDomStorageOf(ohosDir: String): Bool {
    let base = "${ohosDir}/oh_modules/.ohpm"
    var entries: Array<FileInfo>
    try {
        entries = Directory.readFrom(Path(base))
    } catch (e: Exception) {
        return false
    }
    for (info in entries) {
        if (!info.isDirectory() || !info.name.startsWith("@ohos-rs+ability")) {
            continue
        }
        let f = "${base}/${info.name}/oh_modules/@ohos-rs/ability/src/main/ets/webview/DefaultWebview.ets"
        if (!exists(Path(f))) {
            continue
        }
        try {
            if (String.fromUtf8(File.readFrom(f)).contains("domStorageAccess")) {
                return true
            }
        } catch (e: Exception) {
            let _ = e
        }
    }
    return false
}

/** R2-PORT-034 的产出（只报不写，guide 档） */
public func domStorageGapOutcome(ohosDir: String): RuleOutcome {
    let o = RuleOutcome(DOM_STORAGE_RULE_ID, false, "", "", "")
    o.tier = T_GUIDE
    if (!exists(Path(ohosDir))) {
        o.note = "没有 ${ohosDir}（工程还没生成 ohos 脚手架）——跳过"
        return o
    }
    var pkgPath = "${ohosDir}/entry/oh-package.json5"
    if (!exists(Path(pkgPath))) {
        pkgPath = "${ohosDir}/oh-package.json5"
    }
    let pkgText = readFixTextOf(pkgPath)
    if (pkgText.size == 0) {
        o.note = "读不到 entry/oh-package.json5——跳过"
        return o
    }
    // 深度 8（0.39.243）：规则建议的 vendored 路径 `entry/src/main/ets/vendor/ohos-rs-ability/
    // src/main/ets/webview/DefaultWebview.ets` 在第 7 层；旧值 6 到 webview 目录时 depth=0 直接
    // return false ⇒ 按建议补完仍被报缺位（note-gen 复验现场假红）。
    let domInSource = etsHasMarkerUnder("${ohosDir}/entry/src/main/ets", "domStorageAccess", 8)
    let domInOhModules = ohModulesDomStorageOf(ohosDir)
    let note = domStorageGapNoteOf(pkgText, domInSource, domInOhModules)
    if (note.size == 0) {
        o.note = "DOM storage 已开（或没有 @ohos-rs/ability 依赖）——不适用"
        return o
    }
    o.note = note
    return o
}
