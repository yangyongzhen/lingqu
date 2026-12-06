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
