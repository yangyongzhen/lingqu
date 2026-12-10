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
