package lingqu.tests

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

@Test
public func testDesktopApiTokensAreStable(): Unit {
    // 清单本身就是判据：少一个词就会漏一类错误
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
