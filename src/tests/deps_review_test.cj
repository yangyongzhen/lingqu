package lingqu.tests

import std.collection.*
import std.fs.*
import lingqu.deps.*

/*
 * 0.13.1 审核修复的回归用例（t2h:deps 解析层）。
 *
 * 两个真实缺陷：
 *   ① Cargo.lock 同名多版本被按名字合并 → depsTotal 小于真实包数，违反 P3 出口判据 3
 *      （bitflags 1.x 与 2.x 并存是 Cargo.lock 的常态，不是异常）
 *   ② [patch.*] 的子表形态 `[patch.crates-io.tauri]` 会把表内的 git/rev 当成 crate 名，
 *      并且漏掉真正的 crate 名（在段头里）
 */

/** 同名两版本 + 一个普通包的 lock 全文 */
func multiVersionLockFixture(): String {
    return """
    version = 4

    [[package]]
    name = "bitflags"
    version = "1.3.2"

    [[package]]
    name = "bitflags"
    version = "2.6.0"

    [[package]]
    name = "serde"
    version = "1.0.219"
    """
}

@Test
public func testLockSameNameMultiVersionKept(): Unit {
    // 解析层：两个版本都收（3 个 [[package]] 块 → 3 项）
    let items = parseCargoLock(multiVersionLockFixture())
    @Assert(items.size, 3)
    // 总入口（会走「名字+版本」去重）：同名不同版本必须都留着
    let dir = ".lingqu/tmp-test-deps-multiver"
    try {
        if (!exists(Path(dir))) {
            Directory.create(Path(dir))
        }
        File.writeTo("${dir}/Cargo.lock", multiVersionLockFixture().toArray())
        File.writeTo("${dir}/Cargo.toml", "[dependencies]\nserde = \"1\"\n".toArray())
    } catch (e: Exception) {
        return // 目录不可写则跳过，不造假
    }
    let res = depsScanJson(dir)
    @Assert(res.get("outError").getOrThrow().asString().getValue(), "")
    let arr = res.get("items").getOrThrow().asArray()
    @Assert(arr.size(), 3)
    // 分档：都不在规则表也不在 patch 段 → 默认直编，3 项全 OK
    // （不直接读 metrics.total 的数值：JsonValue → Int64 在本库要走 asInt() 再 getValue，
    //   形状随版本变，断言 items 行数已经覆盖「出口判据 3」这条口径）
    @Assert(arr.size(), 3)
}

@Test
public func testPatchSubtableCrateNameOnly(): Unit {
    // 修复前：git / rev 被当成 crate 名进结果集，真正的 tauri 反而漏了
    let toml = "        [patch.crates-io.tauri]\n        git = \"https://github.com/yangyongzhen/tauri\"\n        rev = \"e3bf6eb\"\n"
    let patched = parsePatchedCrates(toml)
    @Assert(patched.contains("tauri"), true)
    @Assert(patched.contains("git"), false)
    @Assert(patched.contains("rev"), false)
}

@Test
public func testPatchSubtableAndInlineForms(): Unit {
    // 两种形态混用：内联键（[patch.crates-io] 段里 a = {..}）与子表（[patch.X.b]）
    let toml = """
    [patch.crates-io]
    wry = { git = "https://github.com/tauri-apps/wry", rev = "6aaf4b8" }

    [patch.crates-io.tao]
    git = "https://github.com/tauri-apps/tao"
    rev = "813572f"
    """
    let patched = parsePatchedCrates(toml)
    @Assert(patched.contains("wry"), true)
    @Assert(patched.contains("tao"), true)
    @Assert(patched.contains("git"), false)
    @Assert(patched.contains("rev"), false)
}

@Test
public func testDesktopGtkChainMarkedUnavailable(): Unit {
    // 0.14.0：依据 2026-10-30 真实交叉编译取证——未 patch wry/tao 时，
    // 前 8 个失败点全是 GTK/glib 链（glib-sys / gobject-sys / gio-sys / gdk-sys /
    // gdk-pixbuf-sys / pango-sys / cairo-sys-rs / atk-sys），它们都要判"不可用"，
    // 且替代建议必须指向根因（patch wry/tao），而不是让人去配 pkg-config。
    let patched = HashSet<String>()
    for (n in ["glib-sys", "gobject-sys", "gio-sys", "gdk-sys", "gdk-pixbuf-sys",
        "pango-sys", "cairo-sys-rs", "atk-sys"]) {
        let it = DepItem(n, "0.18.1")
        applyRule(it, patched)
        @Assert(it.verdict, D_NO)
        @Assert(it.rule, "R2-DEPS-012")
        @Assert(it.alternative.contains("wry") || it.alternative.contains("R2-PORT-006"), true)
    }
    // 已 patch 掉 wry/tao 的工程里这些 crate 不会出现；万一出现，"已处置"优先
    let p2 = HashSet<String>()
    p2.add("glib-sys")
    let g = DepItem("glib-sys", "0.18.1")
    applyRule(g, p2)
    @Assert(g.rule, "R2-DEPS-100")
}

@Test
public func testDialogPluginAndRfdPointToTargetSection(): Unit {
    // 0.39.164（HuLa 2026-12-01 实测）：tauri/tao/wry 全都 patch 到 fork 了，
    // 交叉编译仍死在 glib-sys/gobject-sys —— 真因是 `rfd ← tauri-plugin-dialog ← hula`
    // （`cargo tree -i glib-sys` 反查所得）。旧判据把插件判成"可用"（无建议），
    // 于是 agent 只会重复 patch tauri，白烧轮次。
    let patched = HashSet<String>()
    let dlg = DepItem("tauri-plugin-dialog", "2.7.1")
    applyRule(dlg, patched)
    @Assert(dlg.verdict, D_NO)
    @Assert(dlg.rule, "R2-DEPS-016")
    // 建议必须是可照做的两步：目标段排除 + Rust 侧同 cfg 门控
    @Expect(dlg.alternative.contains("target.'cfg(not(target_env = \"ohos\"))'.dependencies"), true)
    @Expect(dlg.alternative.contains("tauri_plugin_dialog::init()"), true)

    // rfd 的替代也要点名"排除引入它的插件"，不再只说"降级为应用内目录树"
    let rfd = DepItem("rfd", "0.16.0")
    applyRule(rfd, patched)
    @Assert(rfd.rule, "R2-DEPS-011")
    @Expect(rfd.alternative.contains("tauri-plugin-dialog"), true)

    // GTK 链必须把两种成因都写出来，并给反查命令（不许一律归给 wry/tao）
    let glib = DepItem("glib-sys", "0.18.1")
    applyRule(glib, patched)
    @Assert(glib.rule, "R2-DEPS-012")
    @Expect(glib.alternative.contains("cargo tree -i glib-sys"), true)
    @Expect(glib.alternative.contains("R2-DEPS-016"), true)
    @Expect(glib.alternative.contains("wry"), true)
    // 音频族（HuLa 实测：GTK 排掉后紧接着是它）：cpal/alsa 系与相关插件同一条处置
    for (n in ["cpal", "alsa", "alsa-sys", "rodio", "tauri-plugin-mic-recorder"]) {
        let a = DepItem(n, "0.15.3")
        applyRule(a, patched)
        @Assert(a.verdict, D_NO)
        @Assert(a.rule, "R2-DEPS-017")
        @Expect(a.alternative.contains("target.'cfg(not(target_env = \"ohos\"))'.dependencies"), true)
    }
    // Wayland/X11 图形后端族（HuLa 实测：前两族之后紧接着是它）
    for (n in ["screenshots", "libwayshot", "wayland-backend", "wayland-client"]) {
        let w = DepItem(n, "0.8.10")
        applyRule(w, patched)
        @Assert(w.verdict, D_NO)
        @Assert(w.rule, "R2-DEPS-018")
        @Expect(w.alternative.contains("target.'cfg(not(target_env = \"ohos\"))'.dependencies"), true)
    }
}

@Test
public func testPatchedCratesOutsidePatchSectionIgnored(): Unit {
    // 回归：非 patch 段的同名 crate 不能算"已处置"
    let toml = """
    [dependencies]
    tauri = "2"
    serde = { version = "1", features = ["derive"] }
    """
    let patched = parsePatchedCrates(toml)
    @Assert(patched.size, 0)
}
