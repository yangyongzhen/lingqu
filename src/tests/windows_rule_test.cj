package lingqu.tests

import lingqu.port.*
import std.collection.*

/**
 * R2-PORT-029 的单测：`app.windows` 为空 ⇒ 补一条窗口。
 *
 * 现场（2026-12-10 干净 HuLa 真机）：八步全绿、装得上起得来，真机纯黑；
 * `OnPageBegin/OnPageEnd` 全 0，wry 的 `load_url` 一次未被调用——
 * 因为 `app.windows = []`：鸿蒙 `mode:'webview'` 靠配置窗口驱动加载，空数组没有入口。
 */

@Test
public func testWindowsFixOnlyFillsEmptyAppWindows(): Unit {
    // 空数组 ⇒ 补一条 label=main 的窗口
    let empty = "{\n  \"app\": {\n    \"windows\": [],\n    \"security\": {}\n  }\n}\n"
    let fix = windowsFixOf(empty)
    @Assert(fix.size > 0, true)
    @Assert(fix.contains("\"label\": \"main\""), true)
    @Assert(fix.contains("\"width\": 480"), true)
    // **不**擅自塞 `url`：对照三个成功移植仓 —— m3u8dl / note-gen 的窗口都没有 url 也正常，
    // 只有 HuLa（托盘优先、首窗是登录路由）必须 `url: "/login"`。url 属应用专属，留给人工/参照仓。
    @Assert(fix.contains("\"url\""), false)
    @Assert(fix.contains("\"windows\": []"), false)
    // 带空格的写法同样认
    @Assert(windowsFixOf("{\"windows\": [ ]}").contains("\"label\": \"main\""), true)
    // 已有窗口 ⇒ 不适用（幂等：再跑不出新改动）
    let hasOne = "{\"app\": {\"windows\": [{\"label\": \"x\"}]}}"
    @Assert(windowsFixOf(hasOne), "")
    // 没有 windows 键 ⇒ 不适用（别给不相关的工程塞窗口）
    @Assert(windowsFixOf("{\"app\": {\"security\": {}}}"), "")
    // bundle 级的 `"windows": {}` 是对象，不能被当成空窗口
    @Assert(windowsFixOf("{\"bundle\": {\"windows\": {}}}"), "")
}

/**
 * R2-PORT-030（2026-12-11）：窗口**在**、但没有 `url` ⇒ 真机**白页**。
 *
 * 现场（干净 HuLa）：029 补完窗口后黑屏消失、`OnPageEnd=1`，屏幕却纯白——
 * 页面进了 WebView 但不进任何路由，业务 JS 一行没跑。
 *
 * 判据只认 `app.windows` **数组**里的窗口对象；空数组归 029、对象写法/无键/坏 JSON 一律不报
 * （url 属应用专属，四仓对比：hula-ohos 用 /login，m3u8dl / note-gen 不设也正常）。
 */
@Test
public func testWindowUrlGapPointsMissingUrl(): Unit {
    // 主路径：有窗口、没有 url ⇒ 用 label 点名
    let noUrl = "{\"app\": {\"windows\": [{\"label\": \"main\", \"width\": 480, \"height\": 840}]}}"
    @Assert(windowUrlGapOf(noUrl), "窗口 \"main\" 没有 url")
    // 有 url ⇒ 不是缺口（幂等：改完就该安静）
    let withUrl = "{\"app\": {\"windows\": [{\"label\": \"main\", \"url\": \"/login\"}]}}"
    @Expect(windowUrlGapOf(withUrl), "")
    // `url` 出现在**别的层级**不算（security 里的 url / 别的窗口字段）
    let otherLevel = "{\"app\": {\"windows\": [{\"label\": \"main\"}], " +
        "\"security\": {\"url\": \"x\"}}}"
    @Assert(windowUrlGapOf(otherLevel), "窗口 \"main\" 没有 url")
    // 空数组归 029 管，这里不许重复报（否则同一个现场两条规则对着指）
    @Expect(windowUrlGapOf("{\"app\": {\"windows\": []}}"), "")
    // 没有 windows 键 / bundle 级对象写法 / 坏 JSON ⇒ 不适用（不许猜、不许误报）
    @Expect(windowUrlGapOf("{\"app\": {\"security\": {}}}"), "")
    @Expect(windowUrlGapOf("{\"bundle\": {\"windows\": {\"main\": {\"label\": \"m\"}}}}"), "")
    @Expect(windowUrlGapOf("{not json"), "")
    @Expect(windowUrlGapOf(""), "")
    // 多窗口：只点名缺 url 的那个（有 url 的不许被拖进来）
    let multi = "{\"app\": {\"windows\": [" +
        "{\"label\": \"main\", \"url\": \"/\"}, {\"label\": \"tray\", \"width\": 300}]}}"
    @Assert(windowUrlGapOf(multi), "窗口 \"tray\" 没有 url")
    // 没有 label 时用序号点名（别把两个窗口说成一个）
    let noLabel = "{\"app\": {\"windows\": [{\"width\": 1}, {\"width\": 2}]}}"
    @Assert(windowUrlGapOf(noLabel), "第 1 个窗口没有 url、第 2 个窗口没有 url")
}

/** 030 的产出必须是**只报不写**：清单里登记为 detectOnly（不许悄悄变成写回类规则） */
@Test
public func testWindowUrlGapRuleIsDetectOnly(): Unit {
    var registered = false
    for (r in portRules()) {
        if (r.id == "R2-PORT-030") {
            registered = true
            @Assert(r.detectOnly, true)
        }
    }
    @Assert(registered, true)
}
