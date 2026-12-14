package lingqu.tests

import std.collection.*

import lingqu.port.*

/*
 * 0.39.228 单测：R2-PORT-032（桌面 API 调用点没门控）与 R2-PORT-033（门控只做一半）。
 *
 * 两条都是"机械可判"的形状，现场来自 2026-12-13 cc-switch 的 25 个错误：
 *   032 → 7 条 `use` 还在 + 15 条 `.dialog()` / `tray_by_id()` / `maximizable()` / `unminimize()` 调用还在；
 *   033 → 3 条定义被 `not(ohos)` 掉、调用点还在（`get_home_dir` / `CONFIG_LIBRARY_DIR` / `paths_from_dirs`）。
 */

@Test
public func testDesktopApiHitOf(): Unit {
    @Assert(desktopApiHitOf("use tauri_plugin_dialog::DialogExt;"), "tauri_plugin_dialog")
    @Assert(desktopApiHitOf("app.dialog().file().pick_file(|_| {});"), ".dialog(")
    @Assert(desktopApiHitOf("let t = app.tray_by_id(id);"), "tray_by_id(")
    @Assert(desktopApiHitOf("builder.maximizable(false)"), ".maximizable(")
    // 普通代码不算
    @Assert(desktopApiHitOf("let x = 1 + 2;"), "")
}

@Test
public func testDesktopApiGateGapsRespectOhosCfg(): Unit {
    // ① 没门控 ⇒ 报（cc-switch 的原样：`use` 还在）
    let bad = "use tauri_plugin_dialog::DialogExt;\nfn f() {}\n"
    let g1 = desktopApiGateGapsOf("lib.rs", bad)
    @Assert(g1.size, 1)
    @Assert(g1[0].contains("lib.rs:1"), true)
    // ② 调用点所在条目已写 not(ohos) ⇒ 不报
    let ok = "#[cfg(not(target_env = \"ohos\"))]\nfn f(app: AppHandle) {\n    app.dialog().file();\n}\n"
    @Assert(desktopApiGateGapsOf("lib.rs", ok).size, 0)
    // ③ 注释里的示例不算
    let cmt = "// use tauri_plugin_dialog::DialogExt;\nfn g() {}\n"
    @Assert(desktopApiGateGapsOf("lib.rs", cmt).size, 0)
    // ④ 门控写 `all(...)` 也认
    let all = "#[cfg(all(desktop, not(target_env = \"ohos\")))]\nfn h(app: AppHandle) {\n    app.tray_by_id(1);\n}\n"
    @Assert(desktopApiGateGapsOf("tray.rs", all).size, 0)
}

@Test
public func testHalfGateDetectsDefinitionWithoutCallSites(): Unit {
    // ① 定义被门控、调用点还在 ⇒ 报（cc-switch 的 `get_home_dir`）
    let bad = "#[cfg(not(target_env = \"ohos\"))]\nfn get_home_dir() -> String {\n    String::new()\n}\n" +
        "fn use_it() {\n    let p = get_home_dir();\n}\n"
    let g = halfGateGapsOf("claude_desktop_config.rs", bad)
    @Assert(g.size, 1)
    @Assert(g[0].contains("get_home_dir"), true)
    // ② 调用点也门控了 ⇒ 不报
    let ok = "#[cfg(not(target_env = \"ohos\"))]\nfn get_home_dir() -> String {\n    String::new()\n}\n" +
        "#[cfg(not(target_env = \"ohos\"))]\nfn use_it() {\n    let p = get_home_dir();\n}\n"
    @Assert(halfGateGapsOf("x.rs", ok).size, 0)
    // ③ 根本没门控 ⇒ 不归 033 管（该由别的规则报）
    let plain = "fn get_home_dir() -> String { String::new() }\nfn use_it() { get_home_dir(); }\n"
    @Assert(halfGateGapsOf("x.rs", plain).size, 0)
    // ④ const 也认
    let konst = "#[cfg(not(target_env = \"ohos\"))]\nconst CONFIG_LIBRARY_DIR: &str = \"x\";\n" +
        "fn f() -> &'static str {\n    CONFIG_LIBRARY_DIR\n}\n"
    @Assert(halfGateGapsOf("y.rs", konst).size, 1)
}

/**
 * 0.39.228 现场补的用例：源码里有**中文注释**时，判定不能抛异常。
 *
 * 真因：`hasWordOf` 最初用 `line[i..i+n]` 做子串比较——按字节切 `String` 会切在
 * 多字节字符中间，Cangjie 抛 `IllegalArgumentException: Invalid utf8 byte sequence`，
 * 整个 `port` 挂掉（cc-switch 的 `claude_desktop_config.rs` 135 KB、含中文注释，就是这么打死 `port` 的；
 * hula 样本恰好 ASCII 为主 ⇒ 侥幸没暴露）。
 */
@Test
public func testDesktopApiFixHintSplitsTwoFamilies(): Unit {
    // ① 整模块缺失（托盘/菜单）：必须"整块门控 + no-op + 登记平台限制"
    for (tk in ["tauri::tray", "tauri::menu", "tray_by_id(", ".unminimize(", ".maximizable("]) {
        @Assert(desktopApiMissingWholeModuleOf(tk), true)
        let h = desktopApiFixHintOf(tk)
        @Assert(h.contains("整个模块/方法都不存在"), true)
        @Assert(h.contains("no-op"), true)
        @Assert(h.contains("平台限制"), true)
    }
    // ② 依赖已移出的插件（dialog）：成对门控 + 同签名降级实现
    @Assert(desktopApiMissingWholeModuleOf("tauri_plugin_dialog"), false)
    let d = desktopApiFixHintOf("tauri_plugin_dialog")
    @Assert(d.contains("成对"), true)
    @Assert(d.contains("降级"), true)
    @Assert(d.contains("command not found"), true)
}

@Test
public func testChineseCommentsDoNotBreakDecoding(): Unit {
    // ① 中文注释 + 桌面 API 调用 ⇒ 报缺口，且绝不抛异常
    let zh = "// 这里的中文注释很长：配置库目录、home 目录、路径解析都在这个文件里\n" +
        "use tauri_plugin_dialog::DialogExt;\n" +
        "// 再一行中文：文件选择框走 dialog\nfn f() {}\n"
    let gaps = desktopApiGateGapsOf("claude_desktop_config.rs", zh)
    @Assert(gaps.size, 1)
    // ② 中文注释里的裸标识符引用也要能按词边界认出来
    let zh2 = "#[cfg(not(target_env = \"ohos\"))]\nconst CONFIG_LIBRARY_DIR: &str = \"x\";\n" +
        "fn f() -> &'static str {\n    // 中文注释：这里读配置库目录\n    CONFIG_LIBRARY_DIR\n}\n"
    @Assert(halfGateGapsOf("y.rs", zh2).size, 1)
    // ③ hasWordOf 对多字节文本本身不能抛
    @Assert(hasWordOf("中文名字 get_home_dir() 调用", "get_home_dir"), true)
    @Assert(hasWordOf("中文名字 get_home_dir_extra() 调用", "get_home_dir"), false)
}

@Test
public func testDesktopApiTokensAreStable(): Unit {    // 清单本身就是判据：少一个词就会漏一类错误
    let toks = desktopApiTokens()
    @Assert(toks.size >= 10, true)
    var hasDialog = false
    var hasTray = false
    for (t in toks) {
        if (t == "tauri_plugin_dialog") {
            hasDialog = true
        }
        if (t == "tauri::tray") {
            hasTray = true
        }
    }
    @Assert(hasDialog, true)
    @Assert(hasTray, true)
}

/**
 * 0.39.231：**整模块缺失**那一类必须聚合成一条建议（不再逐条列调用点）。
 *
 * 现场（2026-12-14 cc-switch）：032 报 36 处、真错误只有 10 处，全是托盘族；
 * 逐条列点被 agent 读成"10 个地方要补 cfg"，174 轮仍在原地。
 * 判据：① 只把整模块那一类收进聚合桶（dialog 类不算）；② 聚合文案里给出"换模块 + no-op + 登记限制"；
 * ③ 文件去重（同一文件的多个调用点只出现一次文件）。
 */
@Test
public func testWholeModuleGapsAreAggregated(): Unit {
    let gaps = ArrayList<String>()
    gaps.add("src\\tray.rs:18  tauri::menu  ← use tauri::menu::{Menu, MenuItem};")
    gaps.add("src\\tray.rs:3496  tray_by_id(  ← let t = app.tray_by_id(id);")
    gaps.add("src\\lib.rs:382  tray_by_id(  ← app.tray_by_id(TRAY_ID).is_some()")
    gaps.add("src\\commands\\x.rs:12  .dialog(  ← app.dialog().file().pick_file(f);")
    // ① 只挑整模块那一类：3 处（tray.rs 2 + lib.rs 1），dialog 那处不算
    let whole = desktopApiWholeModuleGapsOf(gaps)
    @Assert(whole.size, 3)
    // ② 聚合文案：给出动作、不是逐条列点
    let hint = desktopApiAggregateHintOf(gaps, whole)
    @Assert(hint.contains("整模块缺失 3 处"), true)
    @Assert(hint.contains("#[path"), true)
    @Assert(hint.contains("no-op"), true)
    @Assert(hint.contains("平台限制"), true)
    @Assert(hint.contains("plugin-adaptation.md"), true)
    // ③ 文件去重：tray.rs 两个点 → 只出现一次文件名；非本类的文件不该进聚合文案
    @Assert(hint.contains("src\\tray.rs"), true)
    @Assert(hint.contains("src\\commands\\x.rs"), false)
    // 空输入 / 没有整模块缺口 → 空串（规则层据此不出这一段）
    @Assert(desktopApiAggregateHintOf(gaps, ArrayList<String>()).size, 0)
    @Assert(desktopApiWholeModuleGapsOf(ArrayList<String>()).size, 0)
}
