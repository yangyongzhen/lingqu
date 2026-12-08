package lingqu.tests

import lingqu.port.*
import std.collection.*

/*
 * 0.39.191 单测：鸿蒙启动期三连环的规则化（R2-PORT-022 / 023 / 024）。
 *
 * 这三条的共同点是「现场几乎没有线索」——应用 0.5 s 就 exit(1)，日志插件还没起来、
 * panic hook 抓不到，只有 `libappspawn_helper(exit+144)` 一行栈。所以修法必须是确定性的，
 * 而且**只改认得出的形状**（形状不符就跳过，让人看）。用例把这条纪律钉住。
 */

// ===== R2-PORT-022：http 插件只在桌面注册 =====

let INIT_RS_WITH_HTTP: String = """
fn init_plugins<R: Runtime>(builder: tauri::Builder<R>) -> tauri::Builder<R> {
    builder
        .plugin(tauri_plugin_os::init())
        .plugin(tauri_plugin_http::init())
        .plugin(tauri_plugin_upload::init())
        .plugin(tauri_plugin_clipboard_manager::init());
}
"""

@Test
public func testHttpPluginMovedOffOhos(): Unit {
    let fix = desktopOnlyHttpPlugin(INIT_RS_WITH_HTTP)
    @Expect(fix.changed)
    // 原链上的那行被注掉（带标记）
    @Expect(fix.text.contains("// .plugin(tauri_plugin_http::init())"))
    @Expect(fix.text.contains(HTTP_PLUGIN_MARKER))
    // 语句结束后插入 cfg 门控的独立注册
    @Expect(fix.text.contains("#[cfg(not(target_env = \"ohos\"))]"))
    @Expect(fix.text.contains("let builder = builder.plugin(tauri_plugin_http::init());"))
    // 其余插件仍在链上（不许连带改坏）
    @Expect(fix.text.contains(".plugin(tauri_plugin_os::init())"))
    @Expect(fix.text.contains(".plugin(tauri_plugin_upload::init())"))
}

@Test
public func testHttpPluginIdempotent(): Unit {
    let once = desktopOnlyHttpPlugin(INIT_RS_WITH_HTTP)
    let twice = desktopOnlyHttpPlugin(once.text)
    @Expect(!twice.changed)
    @Expect(twice.text == once.text)
}

@Test
public func testHttpPluginNonChainSkipped(): Unit {
    let src = """
fn x() {
    let p = tauri_plugin_http::init();
}
"""
    let fix = desktopOnlyHttpPlugin(src)
    @Expect(!fix.changed)
    @Expect(fix.text == src)
    @Expect(fix.note.contains("人工"))
}

// ===== R2-PORT-023：日志文件目标改沙箱 =====

let INIT_RS_WITH_LOGDIR: String = """
fn build_log_plugin<R: Runtime>() -> TauriPlugin<R> {
            .targets([
                Target::new(TargetKind::Stdout),
                Target::new(TargetKind::LogDir {
                    file_name: Some("logs".to_string()),
                }),
            ])
}
"""

@Test
public func testLogTargetBecomesSandboxOnOhos(): Unit {
    let fix = sandboxLogTarget(INIT_RS_WITH_LOGDIR)
    @Expect(fix.changed)
    // 原三行被整体替换成一行调用
    @Expect(fix.text.contains("lingqu_log_target(),"))
    // 只剩 helper 里那一处 `Target::new(TargetKind::LogDir`（桌面分支），数组里那处已被替换
    @Expect(fix.text.contains("fn lingqu_log_target() -> Target"))
    @Expect(fix.text.contains(OHOS_LOG_DIR))
    // 桌面分支仍然是 LogDir（没把桌面的行为改掉）
    @Expect(fix.text.contains("TargetKind::LogDir {", ))
}

@Test
public func testLogTargetIdempotent(): Unit {
    let once = sandboxLogTarget(INIT_RS_WITH_LOGDIR)
    let twice = sandboxLogTarget(once.text)
    @Expect(!twice.changed)
    @Expect(twice.text == once.text)
}

@Test
public func testLogTargetUnknownShapeSkipped(): Unit {
    let src = """
    let t = Target::new(TargetKind::LogDir { file_name: Some("logs".to_string()) });
"""
    let fix = sandboxLogTarget(src)
    @Expect(!fix.changed)
    @Expect(fix.text == src)
    // 单行写法会遇到"结构不完整/形状不符"两分支之一，都不许改文件、都要说明跳过
    @Expect(fix.note.contains("跳过"))
}

// ===== R2-PORT-024：配置并入内嵌分支 =====

let CONFIG_RS: String = """
fn get_configuration(app: &AppHandle) -> Result<Settings, ConfigError> {
    #[cfg(not(target_os = "android"))]
    {
        let dir = app.path().resource_dir()?;
        load(dir)
    }
    #[cfg(target_os = "android")]
    {
        let base = include_str!("../assets/base.yaml");
        load_embedded(base)
    }
}
"""

@Test
public func testConfigEmbedsForOhos(): Unit {
    let fix = embeddedConfigForOhos(CONFIG_RS)
    @Expect(fix.changed)
    @Expect(fix.text.contains("#[cfg(not(any(target_os = \"android\", target_env = \"ohos\")))]"))
    @Expect(fix.text.contains("#[cfg(any(target_os = \"android\", target_env = \"ohos\"))]"))
    // 原来的两段分支内容都还在（只改 cfg）
    @Expect(fix.text.contains("resource_dir()"))
    @Expect(fix.text.contains("include_str!(\"../assets/base.yaml\")"))
}

@Test
public func testConfigIdempotent(): Unit {
    let once = embeddedConfigForOhos(CONFIG_RS)
    let twice = embeddedConfigForOhos(once.text)
    @Expect(!twice.changed)
    @Expect(twice.text == once.text)
}

@Test
public func testConfigNoResourceDirSkipped(): Unit {
    let src = """
fn x() {
    let base = include_str!("base.yaml");
}
"""
    let fix = embeddedConfigForOhos(src)
    @Expect(!fix.changed)
    @Expect(fix.note.contains("不适用"))
}

// ===== R2-PORT-026：按 Cargo.toml 声明段门控注册点 =====

let CARGO_MIXED: String = """
[dependencies]
serde = "1"
tauri = "2"

[target.'cfg(target_env = "ohos")'.dependencies]
napi-ohos = "1.1"

[target.'cfg(not(target_env = "ohos"))'.dependencies]
tauri-plugin-dialog = "2"
tauri-plugin-mic-recorder = "2"

[target."cfg(any(target_os = \"android\", target_os = \"ios\"))".dependencies]
tauri-plugin-hula = { path = "../hula" }
"""

@Test
public func testUnavailableCratesPicksOnlyOhosExcluded(): Unit {
    let crates = unavailableCratesOf(CARGO_MIXED)
    // 只出现在"排除 ohos"的段里 ⇒ 鸿蒙编不进来
    @Expect(crates.contains("tauri-plugin-dialog"))
    @Expect(crates.contains("tauri-plugin-mic-recorder"))
    @Expect(crates.contains("tauri-plugin-hula"))
    // [dependencies] 与 ohos 专属段里的 crate 不该被点名
    @Expect(!crates.contains("serde"))
    @Expect(!crates.contains("napi-ohos"))
}

@Test
public func testGateUnavailableChainTail(): Unit {
    let src = """
    let builder = builder
        .plugin(tauri_plugin_os::init())
        .plugin(tauri_plugin_mic_recorder::init());
"""
    let crates = ArrayList<String>()
    crates.add("tauri-plugin-mic-recorder")
    let fix = gateUnavailablePluginRegsOf(src, crates)
    @Expect(fix.changed)
    // 原行被换成 `;` 保住语句结束，并补了 cfg 门控的独立注册
    @Expect(fix.text.contains(";   // ${PLUGIN_REGS_MARKER}"))
    @Expect(fix.text.contains("#[cfg(not(target_env = \"ohos\"))]"))
    @Expect(fix.text.contains("let builder = builder.plugin(tauri_plugin_mic_recorder::init());"))
}

@Test
public func testGateUnavailableMobileBlock(): Unit {
    let src = """
        #[cfg(mobile)]
        let builder = builder
            .plugin(tauri_plugin_safe_area_insets::init())
            .plugin(tauri_plugin_hula::init());
"""
    let crates = ArrayList<String>()
    crates.add("tauri-plugin-safe-area-insets")
    crates.add("tauri-plugin-hula")
    let fix = gateUnavailablePluginRegsOf(src, crates)
    @Expect(fix.changed)
    // 鸿蒙的 mobile 也是 true ⇒ 属性必须收窄
    @Expect(fix.text.contains("#[cfg(all(mobile, not(target_env = \"ohos\")))]"))
}

@Test
public func testGateUnavailableIsIdempotent(): Unit {
    let src = """
        .plugin(tauri_plugin_mic_recorder::init());
"""
    let crates = ArrayList<String>()
    crates.add("tauri-plugin-mic-recorder")
    let once = gateUnavailablePluginRegsOf(src, crates)
    let twice = gateUnavailablePluginRegsOf(once.text, crates)
    @Expect(!twice.changed)
    @Expect(twice.text == once.text)
}

@Test
public func testGateUnavailableNoCratesSkipped(): Unit {
    let fix = gateUnavailablePluginRegsOf("fn x() {}", ArrayList<String>())
    @Expect(!fix.changed)
    @Expect(fix.note.contains("不适用"))
}

// ===== R2-PORT-026 扩展：平台分支成对加宽（0.39.209）=====

@Test
public func testAddOhosToAnyOf(): Unit {
    // 移动分支：裸 any(...) 里补 target_env
    @Assert(addOhosToAnyOf("    #[cfg(any(target_os = \"android\", target_os = \"ios\"))]"),
        "    #[cfg(any(target_os = \"android\", target_os = \"ios\", target_env = \"ohos\"))]")
    // 幂等
    let once = addOhosToAnyOf("    #[cfg(any(target_os = \"android\", target_os = \"ios\"))]")
    @Assert(addOhosToAnyOf(once), once)
    // not(any(...)) 交给 addOhosToNotAnyOf，这里必须原样返回（否则会插错位置）
    let desk = "    #[cfg(not(any(target_os = \"android\", target_os = \"ios\")))]"
    @Assert(addOhosToAnyOf(desk), desk)
}

@Test
public func testWidenMobileCfgPairsOf(): Unit {
    // 主路径：成对的分支一起加宽（只加宽一半会让 OHOS 缺定义）
    let src = """
    #[cfg(not(any(target_os = "android", target_os = "ios")))]
    fn device_id() -> String { machine_uid::get().unwrap_or_default() }

    #[cfg(any(target_os = "android", target_os = "ios"))]
    fn device_id() -> String { get_or_create_device_id() }
    """
    let fix = widenMobileCfgPairsOf(src)
    @Assert(fix.changed, true)
    @Assert(fix.text.contains("#[cfg(not(any(target_os = \"android\", target_os = \"ios\", target_env = \"ohos\")))]"), true)
    @Assert(fix.text.contains("#[cfg(any(target_os = \"android\", target_os = \"ios\", target_env = \"ohos\"))]"), true)
    // 幂等
    let again = widenMobileCfgPairsOf(fix.text)
    @Assert(again.changed, false)
}

@Test
public func testWidenMobileCfgPairsNeedsHuman(): Unit {
    // 只有桌面分支、没有移动分支 ⇒ 不改成"缺定义"的形态，如实报需人工
    let src = """
    #[cfg(not(any(target_os = "android", target_os = "ios")))]
    fn only_desktop() { trash::delete("x"); }
    """
    let fix = widenMobileCfgPairsOf(src)
    @Assert(fix.changed, false)
    @Assert(fix.note.contains("需人工"), true)
    // 没有 cfg：不适用
    let plain = widenMobileCfgPairsOf("fn f() {}")
    @Assert(plain.changed, false)
}

// ===== R2-PORT-025 扩展：capabilities 权限随插件门控（0.39.209）=====

@Test
public func testCapabilityPlatformsJudgement(): Unit {
    @Assert(capabilityHasPlatformsOf("{\"platforms\": [\"macOS\"]}"), true)
    @Assert(capabilityHasPlatformsOf("{\"permissions\": [\"dialog:default\"]}"), false)
    // 有 platforms 且不含 openHarmony ⇒ 不作用于鸿蒙，可承载桌面权限
    @Assert(capabilityPlatformsExcludeOhosOf("{\"platforms\": [\"macOS\", \"windows\", \"linux\"]}"), true)
    @Assert(capabilityPlatformsExcludeOhosOf("{\"platforms\": [\"openHarmony\"]}"), false)
    // 没 platforms = 对所有平台生效（含鸿蒙）⇒ 不能承载
    @Assert(capabilityPlatformsExcludeOhosOf("{\"permissions\": []}"), false)
}

@Test
public func testStripPluginPermsOf(): Unit {
    let cap = """
    {
      "identifier": "default",
      "permissions": [
        "store:default",
        "dialog:default",
        "notification:default"
      ]
    }
    """
    let (stripped, moved) = stripPluginPermsOf(cap, "dialog")
    @Assert(moved.size, 1)
    @Assert(moved[0], "\"dialog:default\"")
    @Assert(stripped.contains("dialog:default"), false)
    @Assert(stripped.contains("store:default"), true)
    @Assert(stripped.contains("notification:default"), true)
    // 没有该插件条目时原样返回（幂等）
    let (same, none) = stripPluginPermsOf(stripped, "dialog")
    @Assert(none.size, 0)
    @Assert(same, stripped)
}

@Test
public func testStripPluginPermsRemovesTrailingComma(): Unit {
    // 摘掉最后一个元素后不能留下尾逗号（JSON 不允许），否则桌面侧直接解析失败
    let cap = """
    {
      "permissions": [
        "store:default",
        "dialog:default"
      ]
    }
    """
    let (stripped, moved) = stripPluginPermsOf(cap, "dialog")
    @Assert(moved.size, 1)
    @Assert(stripped.contains("\"store:default\",\n"), false)
    @Assert(stripped.contains("\"store:default\"\n"), true)
}

@Test
public func testAppendPermsToCapabilityOf(): Unit {
    let desk = """
    {
      "identifier": "desk",
      "platforms": ["macOS", "windows", "linux"],
      "permissions": [
        "global-shortcut:default"
      ]
    }
    """
    let perms = ArrayList<String>()
    perms.add("\"dialog:default\"")
    let out = appendPermsToCapabilityOf(desk, perms)
    @Assert(out.contains("\"dialog:default\","), true)
    // 追加位置在 permissions 数组内、原条目仍在
    @Assert(out.contains("\"global-shortcut:default\""), true)
    let pi = out.indexOf("permissions")
    let di = out.indexOf("dialog:default")
    let gi = out.indexOf("global-shortcut:default")
    @Assert(pi.isSome() && di.isSome() && gi.isSome(), true)
    @Assert(di.getOrThrow() > pi.getOrThrow(), true)
    // 找不到 permissions 键 ⇒ 原样返回（调用方据此判定形状不符）
    @Assert(appendPermsToCapabilityOf("{\"identifier\": \"x\"}", perms), "{\"identifier\": \"x\"}")
}

// ===== sectionActiveForOhos：not(any(…ohos…)) 不许被误判成"对鸿蒙生效"（0.39.211）=====

@Test
public func testSectionActiveForOhos(): Unit {
    // 关键回归：not(any(…target_env = "ohos"…)) 里含 target_env 子串，但整段是排除鸿蒙
    @Assert(sectionActiveForOhos("[target.'cfg(not(any(target_os = \"android\", target_os = \"ios\", target_env = \"ohos\")))'.dependencies]"), false)
    @Assert(sectionActiveForOhos("[target.'cfg(not(target_env = \"ohos\"))'.dependencies]"), false)
    // linux-only（020 收窄后）也排除鸿蒙
    @Assert(sectionActiveForOhos("[target.'cfg(all(target_os = \"linux\", not(target_env = \"ohos\")))'.dependencies]"), false)
    // ohos 专属段 / 普通依赖段 / 其它移动端段
    @Assert(sectionActiveForOhos("[target.'cfg(target_env = \"ohos\")'.dependencies]"), true)
    @Assert(sectionActiveForOhos("[dependencies]"), true)
    @Assert(sectionActiveForOhos("[target.'cfg(target_os = \"android\")'.dependencies]"), false)
}

// ===== R2-PORT-025 扩展（0.39.212）：搬权限时**作用域不能变窄** =====
//
// 现场（note-gen 干净源复验）：`default.json`（作用域 main/screenshot/pdf-print-*/editor-*）
// 里的 `dialog:default` 被搬进 `desktop-screenshot.json`（作用域只有 desktop-screenshot-*）
// ⇒ 主窗口/编辑窗在桌面上静默失去 dialog 权限。下面几条把"覆盖不住就不许搬"钉住。

@Test
public func testCapabilityScopeEntriesOf(): Unit {
    let wide = """
    {
      "identifier": "default",
      "webviews": ["main", "screenshot", "pdf-print-*", "editor-*"],
      "permissions": []
    }
    """
    let es = capabilityScopeEntriesOf(wide)
    @Assert(es.size, 4)
    @Assert(es.contains("main"), true)
    @Assert(es.contains("pdf-print-*"), true)
    // 单行数组形态（desktop-screenshot 那种 windows）
    let narrow = """
    {
      "platforms": ["macOS", "windows", "linux"],
      "windows": ["desktop-screenshot-*"]
    }
    """
    let ns = capabilityScopeEntriesOf(narrow)
    @Assert(ns.size, 1)
    @Assert(ns[0], "desktop-screenshot-*")
    // 没有作用域键 = 作用于全部窗口，必须与"空列表"区分开
    @Assert(capabilityScopeEntriesOf("{\"permissions\": []}").size, 0)
}

@Test
public func testScopeEntryMatchesOf(): Unit {
    @Assert(scopeEntryMatchesOf("*", "main"), true)
    @Assert(scopeEntryMatchesOf("editor-*", "editor-1"), true)
    @Assert(scopeEntryMatchesOf("editor-*", "main"), false)
    @Assert(scopeEntryMatchesOf("main", "main"), true)
    // 不是前缀匹配：main 不许匹配 main2
    @Assert(scopeEntryMatchesOf("main", "main2"), false)
}

@Test
public func testCapabilityScopeCovers(): Unit {
    let src = "{\"webviews\": [\"main\", \"screenshot\", \"pdf-print-*\", \"editor-*\"]}"
    let narrow = "{\"platforms\": [\"macOS\"], \"windows\": [\"desktop-screenshot-*\"]}"
    // 现场那条：桌面那份比来源窄 ⇒ 覆盖不上（不许把权限搬过去）
    @Assert(capabilityScopeCoversOf(narrow, src), false)
    // 桌面那份没有作用域限制 ⇒ 覆盖一切
    @Assert(capabilityScopeCoversOf("{\"platforms\": [\"macOS\"]}", src), true)
    // 通配 `*` ⇒ 覆盖一切
    @Assert(capabilityScopeCoversOf("{\"windows\": [\"*\"]}", src), true)
    // 来源作用于全部窗口、桌面那份是窄的 ⇒ 不算覆盖（反方向也要判对）
    @Assert(capabilityScopeCoversOf(narrow, "{\"permissions\": []}"), false)
    // 逐条覆盖即可（桌面可以更宽）
    @Assert(capabilityScopeCoversOf("{\"windows\": [\"main\", \"editor-*\"]}",
        "{\"webviews\": [\"main\", \"editor-2\"]}"), true)
}

@Test
public func testDesktopDialogCapabilityText(): Unit {
    let src = """
    {
      "identifier": "default",
      "webviews": ["main", "editor-*"],
      "permissions": [
        "dialog:default"
      ]
    }
    """
    let perms = ArrayList<String>()
    perms.add("\"dialog:default\"")
    let out = desktopDialogCapabilityTextOf(src, "lingqu-desktop-dialog-default", perms)
    // 平台只列桌面三件套 ⇒ 这份对鸿蒙不生效（tauri-build 不再要求插件存在）
    @Assert(capabilityPlatformsExcludeOhosOf(out), true)
    // 作用域原样复制（搬完桌面行为不变）
    @Assert(out.contains("\"webviews\": [\"main\", \"editor-*\"]"), true)
    @Assert(capabilityScopeCoversOf(out, src), true)
    @Assert(out.contains("\"dialog:default\""), true)
    @Assert(out.contains("lingqu-desktop-dialog-default"), true)
}

@Test
public func testCapabilityFileBaseOf(): Unit {
    @Assert(capabilityFileBaseOf("/w/app/src-tauri/capabilities/default.json"), "default")
    @Assert(capabilityFileBaseOf("E:\\w\\app\\capabilities\\desktop-screenshot.json"), "desktop-screenshot")
    // 反例：逐字节 `"${b}"` 插值会得到十进制数字串（§4-62），这里断言结果里没有数字串
    @Assert(capabilityFileBaseOf("default.json").contains("100"), false)
}

@Test
public func testCapabilityRewriteKeepsCrlf(): Unit {
    // 0.39.212 实测：CRLF 工程摘一行后整份变 LF ⇒ diff 变成全文件重写。
    // 两个改写函数都必须保持原行尾（幂等性也要按字节成立）。
    let crlf = "{\r\n  \"permissions\": [\r\n    \"store:default\",\r\n    \"dialog:default\"\r\n  ]\r\n}"
    let (stripped, moved) = stripPluginPermsOf(crlf, "dialog")
    @Assert(moved.size, 1)
    @Assert(stripped.contains("\r\n"), true)
    @Assert(stripped.replace("\r\n", "").contains("\n"), false)
    // 追加同样保持
    let perms = ArrayList<String>()
    perms.add("\"dialog:default\"")
    let appended = appendPermsToCapabilityOf(stripped, perms)
    @Assert(appended.contains("\r\n"), true)
    @Assert(appended.replace("\r\n", "").contains("\n"), false)
    // LF 文件不许被改成 CRLF（反方向也要对）
    let (lfOnly, _) = stripPluginPermsOf(crlf.replace("\r\n", "\n"), "dialog")
    @Assert(lfOnly.contains("\r"), false)
}
