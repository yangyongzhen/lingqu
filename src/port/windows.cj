package lingqu.port

/**
 * R2-PORT-029：`app.windows` 为空 ⇒ 补一条窗口（2026-12-10 干净 HuLa 真机实测）。
 *
 * 现场：八步全绿、装得上起得来，真机却是**纯黑**；`OnPageBegin`/`OnPageEnd` 全 0。
 * 用沙箱 beacon 打在 wry 的 `load_url` 上，证明它**一次都没被调用**——因为
 * `tauri.conf.json` 的 `app.windows` 是 `[]`：鸿蒙侧 `mode: 'webview'` 靠**配置里的窗口**
 * 决定加载哪个页面，空数组 = 没有可加载的入口（§4-204 同族："窗口空 ⇒ 真机全黑"）。
 * 同机可用的 m3u8dl / juCang 都有窗口定义，所以它们不黑。
 *
 * 判据：`"windows": []`（app 级，空数组）⇒ 补一条 `label: main` 的窗口；
 * 已有窗口 / 没有 windows 键 ⇒ 不适用（返回 ""）。
 */
public let WINDOWS_RULE_ID: String = "R2-PORT-029"

/** 空窗口的两种写法（真实工程里两种排版都见过） */
public func windowsEmptyMarkerOf(confText: String): Bool {
    return confText.contains("\"windows\": []") || confText.contains("\"windows\": [ ]")
}

/**
 * 纯函数：把空的 `app.windows` 补成一条窗口。返回空串 = 不适用（没有 windows 键或已有窗口）。
 *
 * 只补**第一条**出现的空数组（app 级那份；bundle 级的 `"windows": {}` 是对象，不会被这个匹配碰到）。
 */
public func windowsFixOf(confText: String): String {
    if (!windowsEmptyMarkerOf(confText)) {
        return ""
    }
    let block = "\"windows\": [\n      {\n        \"label\": \"main\",\n" +
        "        \"title\": \"App\",\n        \"width\": 480,\n        \"height\": 840\n      }\n    ]"
    let a = "\"windows\": []"
    if (confText.contains(a)) {
        return confText.replace(a, block)
    }
    return confText.replace("\"windows\": [ ]", block)
}

/** R2-PORT-029 的产出（从 tauri.conf.json 读、按当前内容重算） */
public func windowsOutcome(confPath: String): RuleOutcome {
    let o = RuleOutcome("R2-PORT-029", false, "", "", "")
    o.tier = T_AUTO
    let text = readFixTextOf(confPath)
    if (!windowsEmptyMarkerOf(text)) {
        o.note = "`app.windows` 不为空（或没有 windows 键）——不适用"
        return o
    }
    let after = windowsFixOf(text)
    if (after.size == 0) {
        o.note = "空窗口但没能生成替换块——需人工"
        return o
    }
    o.after = after
    o.applied = true
    o.note = "`app.windows` 是空数组 ⇒ 补一条窗口（鸿蒙靠配置窗口驱动页面加载，空窗口=真机黑屏）"
    return o
}

/** 写回版本：按当前文件内容重算（幂等：已有窗口就不再改） */
public func reapplyWindowsOf(confPath: String): String {
    let before = readFixTextOf(confPath)
    if (before.size == 0) {
        return ""
    }
    return windowsFixOf(before)
}
