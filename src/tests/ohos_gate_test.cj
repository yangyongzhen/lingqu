package lingqu.tests

import lingqu.port.*

/*
 * 0.39.227 单测：R2-PORT-031（源码侧 Linux 专属门控体检）。
 *
 * 钉住的是判定**口径**（纯函数，AGENTS §3）：
 *   · 鸿蒙的 `target_os` 也是 `linux`，所以 `cfg(target_os = "linux")` / `cfg(unix)` 会误编进来；
 *   · 已经写了 `not(target_env = "ohos")` 的不许再报（否则改完还在吵）；
 *   · `not(target_os = "linux")` 本身是在**排除** linux，不算缺口；
 *   · 文件根本不碰 Linux 专属 crate 时不报（否则每个工程都一堆无关噪音）。
 */

@Test
public func testLinuxOnlyHintDetectsDesktopStack(): Unit {
    @Assert(linuxOnlyHintOf("use gtk::prelude::*;"), "gtk")
    @Assert(linuxOnlyHintOf("extern crate webkit2gtk;"), "webkit2gtk")
    @Assert(linuxOnlyHintOf("use wayland_client::Connection;"), "wayland")
    // 纯 std / tauri 的源码不算
    @Assert(linuxOnlyHintOf("use std::fs::File;"), "")
    @Assert(linuxOnlyHintOf(""), "")
}

@Test
public func testLinuxGateGapsReportsMissingOhosExclusion(): Unit {
    // ① 门控只排桌面 Linux，没排鸿蒙 ⇒ 缺口（cc-switch 的原样）
    let bad = "use gtk::prelude::*;\n#[cfg(target_os = \"linux\")]\nfn blur() {}\n"
    let gaps = linuxGateGapsInFileOf("wayland_blur.rs", bad)
    @Assert(gaps.size, 1)
    @Assert(gaps[0].contains("wayland_blur.rs:2"), true)
    // ② 已经排除鸿蒙 ⇒ 不报
    let fixed = "use gtk::prelude::*;\n#[cfg(all(target_os = \"linux\", not(target_env = \"ohos\")))]\nfn blur() {}\n"
    @Assert(linuxGateGapsInFileOf("wayland_blur.rs", fixed).size, 0)
    // ③ `not(target_os = "linux")` 是在排除 linux 本身，不算缺口
    let inverse = "use gtk::prelude::*;\n#[cfg(not(target_os = \"linux\"))]\nfn x() {}\n"
    @Assert(linuxGateGapsInFileOf("x.rs", inverse).size, 0)
    // ④ `cfg(unix)` 在鸿蒙上同样成立 ⇒ 也算缺口
    let unix = "use gtk::prelude::*;\n#[cfg(unix)]\nfn y() {}\n"
    @Assert(linuxGateGapsInFileOf("x.rs", unix).size, 1)
    // ⑤ 文件不碰 Linux 专属 crate ⇒ 一条都不报（防噪音）
    let plain = "use std::fs::File;\n#[cfg(target_os = \"linux\")]\nfn z() {}\n"
    @Assert(linuxGateGapsInFileOf("x.rs", plain).size, 0)
    // ⑥ `not(any(…, target_os = "linux"))` 本身就在排除 linux ⇒ 不报（cc-switch 试运行实测的误报）
    let notAny = "use gtk::prelude::*;\n#[cfg(not(any(target_os = \"macos\", windows, target_os = \"linux\")))]\nfn w() {}\n"
    @Assert(linuxGateGapsInFileOf("x.rs", notAny).size, 0)
    // ⑦ test-only 的 cfg 与产物无关 ⇒ 不报
    let testOnly = "use gtk::prelude::*;\n#[cfg(all(test, unix))]\nfn t() {}\n"
    @Assert(linuxGateGapsInFileOf("x.rs", testOnly).size, 0)
    // ⑧ 但 `all(not(test), unix)` 是**产物要编**的分支 ⇒ 要报
    let nonTest = "use gtk::prelude::*;\n#[cfg(all(not(test), unix))]\nfn u() {}\n"
    @Assert(linuxGateGapsInFileOf("x.rs", nonTest).size, 1)
    // ⑨ #30：`all(not(test), target_os = "linux")` 同样要编（linux 不在 not(...) 内）⇒ 要报
    let nonTestLinux = "use gtk::prelude::*;\n#[cfg(all(not(test), target_os = \"linux\"))]\nfn q() {}\n"
    @Assert(linuxGateGapsInFileOf("x.rs", nonTestLinux).size, 1)
}

@Test
public func testUngatedModuleDecls(): Unit {
    // 无门控的 `mod`（cc-switch 的 src/lib.rs:43 就是这样）
    @Assert(ungatedModuleDeclsOf("mod linux_window_geometry;\n").size, 1)
    @Assert(ungatedModuleDeclsOf("mod linux_window_geometry;\n")[0], "linux_window_geometry")
    @Assert(ungatedModuleDeclsOf("pub mod tray_panel;\n")[0], "tray_panel")
    // 上一行是 cfg 属性 ⇒ 已门控，不报
    @Assert(ungatedModuleDeclsOf("#[cfg(not(target_env = \"ohos\"))]\nmod tray_panel;\n").size, 0)
    // 带函数体的 `mod x { … }` 不是声明，跳过
    @Assert(ungatedModuleDeclsOf("mod inner {\n}\n").size, 0)
    // 中间隔空行仍算已门控（Rust 里空行不影响属性绑定，别把它误报成缺口）
    @Assert(ungatedModuleDeclsOf("#[cfg(test)]\n\nmod x;\n").size, 0)
}

@Test
public func testDirOfPath(): Unit {
    @Assert(dirOfPath("E:/p/src/lib.rs"), "E:/p/src")
    @Assert(dirOfPath("lib.rs"), "")
}
