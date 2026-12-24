package lingqu.tests

import lingqu.*
import std.fs.*

/**
 * 0.39.222：界面版本号的同源校验。
 *
 * 现场（用户实测）：「界面上没有显示版本号」——而左栏那行其实写着「骨架 0.2.0 · cj-tauri 2.0」，
 * 是**写死的假值**（§4-94），早已过期。版本必须来自真实来源，且发版时不可能靠"记得改"。
 *
 * 这里钉三件事：
 *   ① `LINGQU_APP_VERSION` 必须等于 `cjpm.toml` 的 version（漂了门禁红）；
 *   ② 界面确实有版本占位符（`appVer` / `txtAppVer` / `txtFwVer`），且不再出现写死的「骨架 0.2.0」；
 *   ③ `ui_report` 白名单收 `appVersion`、`t2h:env` 收 `version`（§4-60：前后端两处一起加，
 *      漏一处会被静默丢弃——这正是"界面看起来改了、报告里没有"的经典现场）。
 */

/**
 * 从 cjpm.toml 文本里取 `[package]` 的 `  version = "x.y.z"`（取不到返回空串）。
 *
 * 坑（本轮实测）：只找子串 `version = "` 会**先命中 `cjc-version = "1.0.5"`**，
 * 于是断言拿 1.0.5 去比应用版本，门禁直接红。所以匹配串带上行首缩进与换行
 * （`\n  version = "`），`cjc-version` 前面是 `-`，不会被它命中。
 */
func tomlVersionOf(text: String): String {
    let marker = "\n  version = \""
    match (text.indexOf(marker)) {
        case Some(at) =>
            let start = at + marker.size
            match (text.indexOf("\"", start)) {
                case Some(end) => return text[start..end]
                case None => return ""
            }
        case None => return ""
    }
}

@Test
public func testAppVersionMatchesCjpmToml(): Unit {
    let toml = String.fromUtf8(File.readFrom("cjpm.toml"))
    let declared = tomlVersionOf(toml)
    @Assert(declared.size > 0)
    // 关键断言：常量与包版本同源；发版漏改常量时这里红（不靠"记得改"）
    @Assert(LINGQU_APP_VERSION, declared)
    // 界面显示的是「v+版本」，别把 v 编进常量
    @Assert(LINGQU_APP_VERSION.startsWith("v"), false)
}

@Test
public func testUiExposesVersionPlaceholders(): Unit {
    let html = String.fromUtf8(File.readFrom("assets/ui/index.html"))
    // 版本只在左下角状态区显示一处（用户实测：顶栏重复且拥挤，不再放 appVer 徽标）
    @Assert(html.contains("id=\"txtAppVer\""), true)
    @Assert(html.contains("id=\"txtFwVer\""), true)
    @Assert(html.contains("id=\"appVer\""), false)
    // 旧假值必须消失（§4-94：没有真实来源就不写，宁缺勿假）
    @Assert(html.contains("骨架 0.2.0"), false)
    // 回投字段的前端侧（§4-60 两处联动之一）
    @Assert(html.contains("appVersion: window.__appVersion"), true)
}

@Test
public func testVersionIsExposedByBackend(): Unit {
    let src = String.fromUtf8(File.readFrom("src/main.cj"))
    // ui_report 白名单必须有它，否则前端回投被静默丢弃（§4-60 的经典现场）
    @Assert(src.contains("o.put(\"appVersion\""), true)
    // env 是应用版本的唯一来源
    @Assert(src.contains("res.put(\"version\""), true)
    // 框架版本走内置命令，前端要能调到（capabilities 里已放行 system:version）
    let caps = String.fromUtf8(File.readFrom("assets/capabilities/default.json"))
    @Assert(caps.contains("\"system:version\""), true)
}
