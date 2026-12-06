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
