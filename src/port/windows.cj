package lingqu.port

import std.collection.*
import std.fs.*
import stdx.encoding.json.*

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

/**
 * R2-PORT-030：窗口**在**、但没有 `url` ⇒ 真机**白页**（2026-12-11 干净 HuLa 真机实测，只报不写）。
 *
 * 现场：`R2-PORT-029` 补上窗口后，黑屏没了、页面也加载了（`OnPageEnd=1`），屏幕却**纯白**——
 * 窗口没有 `url` ⇒ 页面进了 WebView 但不进任何路由，业务 JS 一行没跑。
 *
 * **为什么只报不写**：url 属**应用专属**（首窗要登录态得用 `"/login"` 这类根路由），
 * 擅自塞一个 url 会把"能跑的工程"改坏（§4-94 同族：没有真实来源就不许写）。
 * 0.39.242（2026-12-24 note-gen 实测）：旧文案拿 note-gen 当「不设 url 也正常」的例子已作废——
 * 它缺 url 时 verify 判 `launch/frontend = unknown`（渲染未证实），真机停在应用自己的错误页；
 * 现在按工程实际给可执行建议：有 `out/index.html` 就建议填 `"url": "index.html"`，
 * 并提醒「错误页 + ARKWEB-CONSOLE 的 getItem/localStorage TypeError」是 DOM storage 未开，不是 url。
 *
 * 判据一律走 JSON 解析（不做字符串扫描，url 里的括号/转义不会骗过它）：
 *   `app.windows` 是数组，其中任一窗口对象**没有 `url` 键** ⇒ 用 label 点名返回缺口；
 *   空数组（029 的事）/ 没有 windows 键 / 对象写法 / 解析失败 ⇒ 返回空串（不适用，不误报）。
 */
public func windowUrlGapOf(confText: String): String {
    if (confText.size == 0) {
        return ""
    }
    try {
        let root = JsonValue.fromStr(confText)
        match (root.kind()) {
            case JsonKind.JsObject => ()
            case _ => return ""
        }
        // 缺键时 getOrThrow 抛异常，由外层 catch 统一回落成"不适用"（不造缺口）
        let appVal = root.asObject().get("app").getOrThrow()
        match (appVal.kind()) {
            case JsonKind.JsObject => ()
            case _ => return ""
        }
        let winsVal = appVal.asObject().get("windows").getOrThrow()
        // 旧版 `"windows": { label: {...} }` 是对象写法：本判据不覆盖（返回空串，不许猜）
        match (winsVal.kind()) {
            case JsonKind.JsArray => ()
            case _ => return ""
        }
        let wins = winsVal.asArray()
        var gaps = ArrayList<String>()
        var i: Int64 = 0
        while (i < wins.size()) {
            let w = wins[i]
            match (w.kind()) {
                case JsonKind.JsObject =>
                    var hasUrl = false
                    match (w.asObject().get("url")) {
                        case Some(_) => hasUrl = true
                        case None => hasUrl = false
                    }
                    if (!hasUrl) {
                        let label = windowJsonStrOf(w, "label")
                        if (label.size > 0) {
                            gaps.add("窗口 \"${label}\" 没有 url")
                        } else {
                            gaps.add("第 ${i + 1} 个窗口没有 url")
                        }
                    }
                case _ => ()
            }
            i++
        }
        var text = ""
        for (g in gaps) {
            if (text.size > 0) {
                text += "、"
            }
            text += g
        }
        return text
    } catch (e: Exception) {
        let _ = e
        return ""
    }
}

/** 取对象里的字符串字段（不是对象/不是字符串/没有该键 ⇒ 空串） */
func windowJsonStrOf(v: JsonValue, key: String): String {
    match (v.kind()) {
        case JsonKind.JsObject =>
            var field: Option<JsonValue> = None
            match (v.asObject().get(key)) {
                case Some(x) => field = Some(x)
                case None => return ""
            }
            let f = field.getOrThrow()
            match (f.kind()) {
                case JsonKind.JsString => return f.asString().getValue()
                case _ => return ""
            }
        case _ => return ""
    }
}

/**
 * R2-PORT-030 的产出：只报不写（`applied=false`，不改用户文件）。
 *
 * `needsHuman=false`：这一条 agent **自己能判**（照同一框架的成功移植仓决定 url），
 * 不该计进 A3 人工介入——计进去等于把"我们没说明白"算成"人必须来一趟"。
 */
public func windowUrlGapOutcome(confPath: String): RuleOutcome {
    let o = RuleOutcome("R2-PORT-030", false, "", "", "")
    o.tier = T_GUIDE
    let text = readFixTextOf(confPath)
    if (text.size == 0) {
        o.note = "读不到 tauri.conf.json——不适用"
        return o
    }
    let gap = windowUrlGapOf(text)
    if (gap.size == 0) {
        o.note = "窗口都带 url（或没有 windows 数组）——不适用"
        return o
    }
    // 0.39.242（2026-12-24 note-gen 实测）：旧文案拿 note-gen 当「不设 url 也正常」的例子已作废；
    // 有 `out/index.html` 时直接给可执行的建议，并把「错误页 ⇒ 先看 DOM storage」说清。
    let projRoot = parentPathOf(parentPathOf(confPath))
    var hasOutIndex = false
    if (projRoot.size > 0 && exists(Path("${projRoot}/out/index.html"))) {
        hasOutIndex = true
    }
    o.note = "${gap}：页面会加载、但不进任何路由 ⇒ 真机表现为**白页**或停在应用自己的错误页" +
        "（2026-12-11 干净 HuLa 实测：`OnPageEnd=1`、截图纯白、console 零输出；" +
        "2026-12-24 note-gen 实测：缺 url 时 verify 判 `launch/frontend = unknown`（渲染未证实））。" +
        "url 属**应用专属**，不擅自塞——照同一框架的成功移植仓决定：首窗要登录态用 \"/login\" 这类根路由"
    if (hasOutIndex) {
        o.note += "；本工程 `out/index.html` 存在 ⇒ 填 `\"url\": \"index.html\"`"
    }
    o.note += "。**若是应用自己的错误页**（hilog 的 `ARKWEB-CONSOLE` 有 `getItem`/`localStorage` TypeError）" +
        "⇒ 那不是 url 问题，是 DOM storage 未开（`@ohos-rs/ability` 的 `DefaultWebview.ets` 补 `.domStorageAccess(true)`）。" +
        "改完必须 build 重编 .so（tauri.conf.json 是编译期嵌入）"
    return o
}

/** 取父目录（`/` 与 `\` 都认；到根/无分隔符返回空串）——本包内路径推导用，与 main.cj 的 parentDirOf 同口径 */
func parentPathOf(p: String): String {
    let bs = p.toArray()
    var i = Int64(bs.size) - 1
    while (i >= 0) {
        if (bs[i] == 47 || bs[i] == 92) {
            if (i == 0) {
                return ""
            }
            return p[0..i]
        }
        i -= 1
    }
    return ""
}
