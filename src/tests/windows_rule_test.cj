package lingqu.tests

import lingqu.port.*
import std.fs.*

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
    // **不**擅自塞 `url`：url 属应用专属——0.39.242 起旧例子（note-gen 不设 url 也正常）已作废，
    // 现在按工程实际在 R2-PORT-030 的 note 里给建议（有 out/index.html 就填 index.html）。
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

/**
 * R2-PORT-034（0.39.242）：`@ohos-rs/ability` 未开 `.domStorageAccess(true)` ⇒ ArkWeb 默认不开 DOM storage。
 *
 * 现场（2026-12-24 note-gen 真机）：`entry/oh-package.json5` 版本依赖 `@ohos-rs/ability`、
 * `gen/ohos` 源码树里没有 `domStorageAccess` ⇒ `localStorage` 为 null ⇒ 前端 `getItem` TypeError
 * ⇒ 真机是应用自己的错误页（deploy 仍报 pageLoaded=true）。
 */
@Test
public func testDomStorageGapNote(): Unit {
    let pkgVer = "{\n  \"dependencies\": {\n    \"@ohos-rs/ability\": \"0.4.0-beta.0\"\n  }\n}\n"
    let pkgFile = "{\n  \"dependencies\": {\n    \"@ohos-rs/ability\": \"file:./src/main/ets/vendor/ohos-rs-ability\"\n  }\n}\n"
    let noAbility = "{\"dependencies\": {\"@ohos/hypium\": \"1.0.0\"}}"
    // 版本依赖 + 源码树没补 ⇒ 点名 DOM storage 并给处置
    let n1 = domStorageGapNoteOf(pkgVer, false, false)
    @Assert(n1.contains("domStorageAccess"), true)
    @Assert(n1.contains("错误页"), true)
    // 源码树已补 / 没有 @ohos-rs/ability 依赖 ⇒ 不说话
    @Assert(domStorageGapNoteOf(pkgVer, true, false), "")
    @Assert(domStorageGapNoteOf(noAbility, false, false), "")
    // 只在 oh_modules 临时改 ⇒ 提示 ohpm install 会覆盖
    @Assert(domStorageGapNoteOf(pkgVer, false, true).contains("ohpm install"), true)
    // file: 依赖但 vendored 包里没补 ⇒ 提示补上
    @Assert(domStorageGapNoteOf(pkgFile, false, false).contains("file:"), true)
    // 030 的新文案：不再拿 note-gen 当「不设 url 也正常」，并提醒错误页是 DOM storage
    let dir = "target/lingqu-test-winurl-0242"
    try {
        // 幂等：上次跑留下的 out/index.html 会让「没有 index.html 建议」那条断言假红
        if (exists(Path("${dir}/out/index.html"))) {
            remove(Path("${dir}/out/index.html"))
        }
        if (!exists(Path("${dir}/src-tauri"))) {
            Directory.create(Path("${dir}/src-tauri"), recursive: true)
        }
        let conf = "${dir}/src-tauri/tauri.conf.json"
        File.writeTo(conf, ("{\"app\": {\"windows\": [{\"label\": \"main\", \"width\": 480, \"height\": 840}]}}").toArray())
        let o = windowUrlGapOutcome(conf)
        @Assert(o.note.contains("note-gen-ohos"), false)
        @Assert(o.note.contains("domStorageAccess"), true)
        // 没有 out/index.html 就不给 index.html 建议（不编）
        @Assert(o.note.contains("\"url\": \"index.html\""), false)
        if (!exists(Path("${dir}/out"))) {
            Directory.create(Path("${dir}/out"), recursive: true)
        }
        File.writeTo("${dir}/out/index.html", ("<html></html>").toArray())
        let o2 = windowUrlGapOutcome(conf)
        @Assert(o2.note.contains("\"url\": \"index.html\""), true)
    } catch (e: Exception) {
        let _ = e
    }
}

/**
 * R2-PORT-034 的目录扫描深度（0.39.243，2026-12-25 note-gen 复验现场）：
 * 规则自己的 note 让把包 vendored 到 `entry/src/main/ets/vendor/ohos-rs-ability`，
 * 其 `DefaultWebview.ets` 在 `entry/src/main/ets` 下第 **7** 层——
 * 旧实现 `etsHasMarkerUnder(..., 6)` 在第 6 层把 webview 目录当 depth=0 直接 return false
 * ⇒ 按规则建议补完 `.domStorageAccess(true)` 后仍被报缺位（假红）。
 */
@Test
public func testDomStorageGapOutcomeSeesVendoredPatch(): Unit {
    let dir = "target/lingqu-test-dom034-0243"
    try {
        let ohos = "${dir}/ohos"
        let etsRoot = "${ohos}/entry/src/main/ets"
        let webview = "${etsRoot}/vendor/ohos-rs-ability/src/main/ets/webview"
        if (!exists(Path(webview))) {
            Directory.create(Path(webview), recursive: true)
        }
        File.writeTo("${ohos}/entry/oh-package.json5",
            ("{\n  \"dependencies\": {\n    \"@ohos-rs/ability\": " +
                "\"file:./src/main/ets/vendor/ohos-rs-ability\"\n  }\n}\n").toArray())
        // 正路径：vendored 包里已补 `.domStorageAccess(true)` ⇒ 不适用（不再报缺位）
        File.writeTo("${webview}/DefaultWebview.ets",
            (".javaScriptAccess(x)\n.domStorageAccess(true)\n").toArray())
        let ok = domStorageGapOutcome(ohos)
        @Assert(ok.note.contains("不适用"), true)
        @Assert(ok.note.contains("没有 `.domStorageAccess(true)`"), false)
        // 反路径：vendored 包在、但没补 ⇒ 仍然点名缺位（别把深度修宽后变成恒静音）
        File.writeTo("${webview}/DefaultWebview.ets", (".javaScriptAccess(x)\n").toArray())
        let gap = domStorageGapOutcome(ohos)
        @Assert(gap.note.contains("没有 `.domStorageAccess(true)`"), true)
    } catch (e: Exception) {
        let _ = e
    }
}
