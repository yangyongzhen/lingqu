package lingqu.tests

import std.collection.*
import lingqu.port.*

/*
 * t2h:port 单测（P4 第一刀：Cargo.toml 六条规则）。
 * 主路径（habit-tree 迁移前 Cargo.toml 逐条应用）+ 幂等（T4-6）+ 错误路径（格式不认识跳过）。
 */

/** habit-tree 迁移前 Cargo.toml 的精简复刻（main 分支 @ 0a1 前后，结构与真实文件一致） */
func cargoBeforeFixture(): String {
    return """
    [package]
    name = "grove"
    version = "1.1.0"
    description = "Visualize your growth - fractal habit trees"
    edition = "2021"

    [lib]
    name = "grove_lib"
    # 桌面版仅需 rlib（cdylib/staticlib 是移动端预留）
    crate-type = ["rlib"]

    [build-dependencies]
    tauri-build = { version = "2", features = [] }

    [dependencies]
    tauri = { version = "2", features = [] }
    serde = { version = "1", features = ["derive"] }
    serde_json = "1"
    redb = "2"
    chrono = "0.4"
    base64 = "0.22"

    [profile.release]
    strip = true
    """
}

@Test
public func testAllSixRulesApplyOnUnmigrated(): Unit {
    let res = applyCargoTomlRules(cargoBeforeFixture())
    // 主路径：六条规则全部 applied
    @Assert(res.appliedCount(), 6)
    let ids = ArrayList<String>()
    for (o in res.outcomes) {
        ids.add(o.id)
    }
    @Assert(ids.contains("R2-PORT-001"), true)
    @Assert(ids.contains("R2-PORT-002"), true)
    @Assert(ids.contains("R2-PORT-003"), true)
    @Assert(ids.contains("R2-PORT-004"), true)
    @Assert(ids.contains("R2-PORT-005"), true)
    @Assert(ids.contains("R2-PORT-006"), true)
}

@Test
public func testTransformedContentIsRight(): Unit {
    let res = applyCargoTomlRules(cargoBeforeFixture())
    let t = res.afterText
    // 001：cdylib 进 crate-type
    @Assert(t.contains("\"staticlib\", \"cdylib\", \"rlib\""), true)
    // 002：tauri 钉 =2.11.5 且 features 合并了 custom-protocol 与 protocol-asset
    @Assert(t.contains("version = \"=2.11.5\""), true)
    @Assert(t.contains("custom-protocol"), true)
    @Assert(t.contains("protocol-asset"), true)
    // 003：tauri-build 钉 =2.6.3
    @Assert(t.contains("tauri-build = { version = \"=2.6.3\""), true)
    // 004：wry 钉版 + 关 default-features
    @Assert(t.contains("wry = { version = \"=0.56.0\", default-features = false }"), true)
    // 005：OHOS target 段（napi 桥接）
    @Assert(t.contains("cfg(target_env = \"ohos\")"), true)
    @Assert(t.contains("napi-ohos"), true)
    // 006：patch 段（fork + rev 固定）
    @Assert(t.contains("[patch.crates-io]"), true)
    @Assert(t.contains(OHOS_TAURI_REV), true)
    @Assert(t.contains("[patch.\"${OHOS_ABILITY_UPSTREAM}\"]"), true)
}

@Test
public func testIdempotentSecondRun(): Unit {
    // T4-6 核心：改过的文件再跑一遍，六条规则全部 applied=false，文本不变
    let first = applyCargoTomlRules(cargoBeforeFixture())
    @Assert(first.appliedCount(), 6)
    let second = applyCargoTomlRules(first.afterText)
    @Assert(second.appliedCount(), 0)
    @Assert(isIdempotent(first), true)
    @Assert(second.afterText == first.afterText, true)
}

@Test
public func testAlreadyPatchedProjectSkipsAll(): Unit {
    // 错误路径的反面：已迁移工程（有 [patch 段）——六条全跳过，文本逐字节不变
    let res = applyCargoTomlRules(cargoBeforeFixture())
    let migrated = applyCargoTomlRules(res.afterText).afterText
    let again = applyCargoTomlRules(migrated)
    @Assert(again.appliedCount(), 0)
    @Assert(again.afterText == migrated, true)
}

@Test
public func testNonTauriProjectSkipsPins(): Unit {
    // 边界：非 Tauri 工程（没有 tauri/tauri-build/wry 依赖行）——钉版规则跳过不崩
    let text = """
    [package]
    name = "plain"
    version = "0.1.0"

    [dependencies]
    serde = "1"
    """
    let res = applyCargoTomlRules(text)
    for (o in res.outcomes) {
        if (o.id == "R2-PORT-002" || o.id == "R2-PORT-003" || o.id == "R2-PORT-004") {
            @Assert(o.applied, false)
        }
    }
}

@Test
public func testQuotedValueHelpersEdge(): Unit {
    // 行级工具的边界：没有 = / 没有引号 / features 缺右括号
    @Assert(keyOf("tauri = { version = \"2\" }"), "tauri")
    @Assert(keyOf("# 注释行"), "")
    @Assert(featuresInnerOf("tauri = { version = \"2\", features = [\"a\", \"b\"] }"), "\"a\", \"b\"")
    @Assert(featuresInnerOf("tauri = { version = \"2\" }"), "")
    @Assert(leadingIndentOf("    indented"), "    ")
    @Assert(leadingIndentOf("no-indent"), "")
}

@Test
public func testFixTauriTablesVersionOf(): Unit {
    // 现场（note-gen 2026-12-07）：主依赖已钉 =2.11.5，target 专属表还写 =2.11.6
    // ⇒ cargo 报 failed to select a version for `tauri`（两处声明打架）
    let lines = ArrayList<String>()
    lines.add("[dependencies]")
    lines.add("tauri = { version = \"=2.11.5\", features = [\"custom-protocol\"] }")
    lines.add("")
    lines.add("[target.'cfg(not(any(target_os = \"android\", target_os = \"ios\")))'.dependencies.tauri]")
    lines.add("version = \"=2.11.6\"")
    lines.add("features = []")
    let o = RuleOutcome("R2-PORT-002", false, "", "", "")
    let fixed = fixTauriTablesVersionOf(lines, o)
    @Assert(fixed.size, 6)
    @Assert(fixed[4], "version = \"=2.11.5\"")
    @Assert(fixed[1].contains("\"=2.11.5\""), true)  // 主依赖行不动
    @Assert(o.applied, true)
    // 幂等：已钉好再跑一次不应改（否则每轮 apply 都报 applied，回滚表会漂）
    let o2 = RuleOutcome("R2-PORT-002", false, "", "", "")
    let again = fixTauriTablesVersionOf(fixed, o2)
    @Assert(o2.applied, false)
    @Assert(again[4], "version = \"=2.11.5\"")
    // 边界：没有 tauri 依赖表时不动任何行，也不报 applied
    let plain = ArrayList<String>()
    plain.add("[dependencies]")
    plain.add("serde = { version = \"1\", features = [\"derive\"] }")
    plain.add("version = \"0.1.0\"")
    let o3 = RuleOutcome("R2-PORT-002", false, "", "", "")
    let kept = fixTauriTablesVersionOf(plain, o3)
    @Assert(o3.applied, false)
    @Assert(kept[2], "version = \"0.1.0\"")
}

// ===== R2-PORT-006 判据修正（0.39.207，note-gen 实测）=====

@Test
public func testCrateNameOfDepLineOf(): Unit {
    @Assert(crateNameOfDepLineOf("tauri = { git = \"x\" }"), "tauri")
    @Assert(crateNameOfDepLineOf("tauri-build={ version = \"2\" }"), "tauri-build")
    @Assert(crateNameOfDepLineOf("  wry = \"0.56\""), "wry")
    @Assert(crateNameOfDepLineOf(""), "")
}

@Test
public func testSectionDefinesCrateOf(): Unit {
    let lines = ArrayList<String>()
    lines.add("tauri = { git = \"fork\" }")
    lines.add("tauri-plugin-clipboard = { path = \"vendor/x\" }")
    // 整名匹配：tauri 命中，tauri-build 不能被 tauri 那一行蒙过去
    @Assert(sectionDefinesCrateOf(lines, 0, lines.size, "tauri"), true)
    @Assert(sectionDefinesCrateOf(lines, 0, lines.size, "tauri-build"), false)
    @Assert(sectionDefinesCrateOf(lines, 0, lines.size, "wry"), false)
}

@Test
public func testPatchRuleTopsUpExistingPatchSection(): Unit {
    // 现场（note-gen）：[patch.crates-io] 只有 clipboard path，tauri 仍是 crates.io 版。
    // 旧判据看到 "[patch" 就跳过 ⇒ 官方 tauri 拉 gtk ⇒ glib-sys build script 失败。
    let text = """
    [package]
    name = "notegen"
    version = "0.1.0"

    [lib]
    name = "tauri_app_lib"
    crate-type = ["staticlib", "cdylib", "rlib"]

    [dependencies]
    tauri = { version = "=2.11.5", features = ["custom-protocol", "protocol-asset"] }

    [patch.crates-io]
    tauri-plugin-clipboard = { path = "vendor/tauri-plugin-clipboard" }
    """
    let res = applyCargoTomlRules(text)
    // 原有 patch 必须留着
    @Assert(res.afterText.contains("tauri-plugin-clipboard = { path = \"vendor/tauri-plugin-clipboard\" }"), true)
    // fork 替换要补齐（抽查三条 + ability 段）
    @Assert(res.afterText.contains("tauri = { git = \"https://github.com/yangyongzhen/tauri\""), true)
    @Assert(res.afterText.contains("wry = { git = \"https://github.com/tauri-apps/wry\""), true)
    @Assert(res.afterText.contains("tao = { git = \"https://github.com/tauri-apps/tao\""), true)
    @Assert(res.afterText.contains("openharmony-ability = { git = \"https://github.com/yangyongzhen/openharmony-ability\""), true)
    // 幂等：再跑一次不再"补"
    let again = applyCargoTomlRules(res.afterText)
    var patched: Int64 = 0
    for (o in again.outcomes) {
        if (o.id == "R2-PORT-006" && o.applied) {
            patched += 1
        }
    }
    @Assert(patched, 0)
}

// ===== R2-PORT-020 扩展：linux / unix 专属段收窄（0.39.209，note-gen 实测）=====

@Test
public func testIsLinuxOnlyTargetSectionOf(): Unit {
    // 主路径：linux 段 / unix 段都要认（鸿蒙 target_os 也是 linux）
    @Assert(isLinuxOnlyTargetSectionOf("[target.'cfg(target_os = \"linux\")'.dependencies]"), true)
    @Assert(isLinuxOnlyTargetSectionOf("[target.'cfg(unix)'.dependencies]"), true)
    // 转义引号形态（TOML 里用双引号包 cfg 时）
    @Assert(isLinuxOnlyTargetSectionOf("[target.\"cfg(target_os = \\\"linux\\\")\".dependencies]"), true)
    // 已处理过 / 就是 ohos 段 / 其它平台段 / 非 target 段：一律不碰
    @Assert(isLinuxOnlyTargetSectionOf("[target.'cfg(all(target_os = \"linux\", not(target_env = \"ohos\")))'.dependencies]"), false)
    @Assert(isLinuxOnlyTargetSectionOf("[target.'cfg(target_env = \"ohos\")'.dependencies]"), false)
    @Assert(isLinuxOnlyTargetSectionOf("[target.'cfg(target_os = \"windows\")'.dependencies]"), false)
    @Assert(isLinuxOnlyTargetSectionOf("[dependencies]"), false)
    @Assert(isLinuxOnlyTargetSectionOf(""), false)
    // 混合平台（linux + macos）不算「linux 专属」——留给人工，别乱包
    @Assert(isLinuxOnlyTargetSectionOf("[target.'cfg(any(target_os = \"linux\", target_os = \"macos\"))'.dependencies]"), false)
}

@Test
public func testNarrowLinuxTargetSectionOf(): Unit {
    @Assert(narrowLinuxTargetSectionOf("[target.'cfg(target_os = \"linux\")'.dependencies]"),
        "[target.'cfg(all(target_os = \"linux\", not(target_env = \"ohos\")))'.dependencies]")
    @Assert(narrowLinuxTargetSectionOf("[target.'cfg(unix)'.dependencies]"),
        "[target.'cfg(all(unix, not(target_env = \"ohos\")))'.dependencies]")
    // 转义形态必须产出转义形态（否则 TOML 串会提前截断）
    @Assert(narrowLinuxTargetSectionOf("[target.\"cfg(target_os = \\\"linux\\\")\".dependencies]"),
        "[target.\"cfg(all(target_os = \\\"linux\\\", not(target_env = \\\"ohos\\\")))\".dependencies]")
    // 幂等：包过一次就不该再包
    let once = narrowLinuxTargetSectionOf("[target.'cfg(target_os = \"linux\")'.dependencies]")
    @Assert(narrowLinuxTargetSectionOf(once), once)
    // 非 linux 段原样返回
    @Assert(narrowLinuxTargetSectionOf("[target.'cfg(target_os = \"windows\")'.dependencies]"),
        "[target.'cfg(target_os = \"windows\")'.dependencies]")
    // #23：双引号段头本身不含转义引号时，内层也要转义（单引号段头才写裸引号）
    @Assert(narrowLinuxTargetSectionOf("[target.\"cfg(unix)\".dependencies]"),
        "[target.\"cfg(all(unix, not(target_env = \\\"ohos\\\")))\".dependencies]")
}

@Test
public func testAddOhosToNotAnyRespectsHeaderQuoteStyle(): Unit {
    // #23：双引号 TOML 串里插的内层引号必须转义
    @Assert(addOhosToNotAnyOf("[target.\"cfg(not(any(unix, windows)))\".dependencies]"),
        "[target.\"cfg(not(any(unix, windows, target_env = \\\"ohos\\\")))\".dependencies]")
    // 单引号字面串：内层写裸引号
    @Assert(addOhosToNotAnyOf("[target.'cfg(not(any(target_os = \"android\", target_os = \"ios\")))'.dependencies]"),
        "[target.'cfg(not(any(target_os = \"android\", target_os = \"ios\", target_env = \"ohos\")))'.dependencies]")
}

@Test
public func testPatchSectionRuleIgnoresSubtableHeader(): Unit {
    // #32：`[patch.crates-io.serde]` 子表不能被当成 `[patch.crates-io]` 而把 fork 条目插进去
    let toml = "[dependencies]\ntauri = \"2\"\n\n[patch.crates-io.serde]\ngit = \"https://example.com/s\"\n"
    let res = applyCargoTomlRules(toml)
    @Assert(res.afterText.contains("[patch.crates-io]"), true)
    @Assert(res.afterText.contains("[patch.crates-io.serde]\ngit = \"https://example.com/s\""), true)
    // 子表没有被污染（旧实现会把注释和 fork 条目插到子表第一行下面）
    @Assert(res.afterText.contains("[patch.crates-io.serde]\n# === lingqu"), false)
}

@Test
public func testTauriBuildPinTargetsVersionKeyOnly(): Unit {
    // #34：features 排在 version 前面时不能改错引号串；tauri-build-helper 不能被误匹配
    let toml = "[build-dependencies]\ntauri-build = { features = [\"codegen\"], version = \"2.5.0\" }\n"
    let res = applyCargoTomlRules(toml)
    @Assert(res.afterText.contains("version = \"=2.6.3\""), true)
    @Assert(res.afterText.contains("features = [\"codegen\"]"), true)
    // 无关依赖 tauri-build-helper：一行都不能动
    let helper = "[build-dependencies]\ntauri-build-helper = \"1.0\"\n"
    let res2 = applyCargoTomlRules(helper)
    @Assert(res2.afterText.contains("tauri-build-helper = \"1.0\""), true)
    @Assert(res2.afterText.contains("=2.6.3"), false)
    // 普通字符串形态照旧钉版本
    let plain = "[build-dependencies]\ntauri-build = \"2.5.0\"\n"
    @Assert(applyCargoTomlRules(plain).afterText.contains("tauri-build = \"=2.6.3\""), true)
}

@Test
public func testApplyRulesNarrowsLinuxSection(): Unit {
    // 端到端（文本级）：linux 专属段被收窄，且其它段不动
    let text = """
    [package]
    name = "demo"
    version = "0.1.0"

    [dependencies]
    serde = "1"

    [target.'cfg(target_os = "linux")'.dependencies]
    keyring = { version = "3", features = ["async-secret-service"] }
    """
    let res = applyCargoTomlRules(text)
    @Assert(res.afterText.contains("[target.'cfg(all(target_os = \"linux\", not(target_env = \"ohos\")))'.dependencies]"), true)
    @Assert(res.afterText.contains("keyring = { version = \"3\""), true)
    // 幂等：再跑一次不应再改段头
    let again = applyCargoTomlRules(res.afterText)
    @Assert(again.afterText.contains("cfg(all(target_os = \"linux\", not(target_env = \"ohos\")))"), true)
    @Assert(again.afterText.contains("all(all("), false)
}

@Test
public func testNarrowLinuxTargetSectionOfIndented(): Unit {
    // 真实 .toml 里段头常带缩进；曾因在收窄函数里对**原始行**再判一次 startsWith("[target")
    // 而直接返回原样 ⇒ 整条 020 规则误报"跳过"（note-gen 端到端用例就是这么红的）
    @Assert(narrowLinuxTargetSectionOf("    [target.'cfg(target_os = \"linux\")'.dependencies]"),
        "    [target.'cfg(all(target_os = \"linux\", not(target_env = \"ohos\")))'.dependencies]")
    @Assert(isLinuxOnlyTargetSectionOf("    [target.'cfg(unix)'.dependencies]"), true)
    // 幂等：缩进形态第二次也不该再包
    let once = narrowLinuxTargetSectionOf("    [target.'cfg(target_os = \"linux\")'.dependencies]")
    @Assert(narrowLinuxTargetSectionOf(once), once)
}

@Test
public func testApplyRulesNarrowsAllDesktopSectionsInOnePass(): Unit {
    // 同一份 Cargo.toml 里既有 not(any(android,ios)) 段、又有 cfg(target_os="linux") 段
    // ⇒ 必须一趟全改。原实现在第一处命中就 return，linux 段要等第二次 port --apply
    //（note-gen 干净源实测：run1 只改前一处、run2 才轮到 linux 段 ⇒ "一次过"不成立）
    let text = """
    [package]
    name = "demo"
    version = "0.1.0"

    [dependencies]
    serde = "1"

    [target.'cfg(not(any(target_os = "android", target_os = "ios")))'.dependencies]
    screenshots = "0.8"

    [target.'cfg(target_os = "linux")'.dependencies]
    keyring = "3"
    """
    let res = applyCargoTomlRules(text)
    @Assert(res.afterText.contains("not(any(target_os = \"android\", target_os = \"ios\", target_env = \"ohos\"))"), true)
    @Assert(res.afterText.contains("[target.'cfg(all(target_os = \"linux\", not(target_env = \"ohos\")))'.dependencies]"), true)
    // 一趟改完后应幂等（再跑没有 applied 的 020）
    let again = applyCargoTomlRules(res.afterText)
    var applied020: Int64 = 0
    for (o in again.outcomes) {
        if (o.id == "R2-PORT-020" && o.applied) {
            applied020 += 1
        }
    }
    @Assert(applied020, 0)
}

// ===== R2-PORT-028：reqwest 的 TLS 后端族（0.39.211，note-gen 实测）=====

@Test
public func testSwapDefaultTlsOf(): Unit {
    @Assert(swapDefaultTlsOf("reqwest = { features = [\"json\", \"default-tls\"] }"),
        "reqwest = { features = [\"json\", \"rustls-tls\"] }")
    // 没有 default-tls 就不动
    let plain = "reqwest = { features = [\"rustls-tls\"] }"
    @Assert(swapDefaultTlsOf(plain), plain)
}

@Test
public func testRewriteTlsFamilyDepOf(): Unit {
    // 形态 A：字符串版本 ⇒ 内联表 + rustls
    @Assert(rewriteTlsFamilyDepOf("reqwest_dav = \"=0.2.1\"", "reqwest_dav"),
        "reqwest_dav = { version = \"=0.2.1\", default-features = false, features = [\"rustls-tls\"] }")
    // 形态 B：已有 features ⇒ 合并（不丢原有项）
    let withFeat = "    reqwest_dav = { version = \"=0.2.1\", features = [\"stream\"] }"
    let fixed = rewriteTlsFamilyDepOf(withFeat, "reqwest_dav")
    @Assert(fixed.contains("\"stream\""), true)
    @Assert(fixed.contains("\"rustls-tls\""), true)
    @Assert(fixed.contains("default-features = false"), true)
    @Assert(fixed.startsWith("    reqwest_dav"), true)  // 缩进保留
    // 幂等
    let again = rewriteTlsFamilyDepOf(fixed, "reqwest_dav")
    @Assert(again, fixed)
    // 多行 features / 其它 crate / 注释：一律不动
    let multi = "reqwest_dav = { version = \"=0.2.1\", features = ["
    @Assert(rewriteTlsFamilyDepOf(multi, "reqwest_dav"), multi)
    let other = "reqwest = \"0.12\""
    @Assert(rewriteTlsFamilyDepOf(other, "reqwest_dav"), other)
    let commented = "# reqwest_dav = \"=0.2.1\""
    @Assert(rewriteTlsFamilyDepOf(commented, "reqwest_dav"), commented)
}

@Test
public func testRewriteTlsFamilyDepOfEdgeCases(): Unit {
    // #22-1：只有 default-features = true 没有 features 键 ⇒ 必须补 features 并关掉默认特性
    let onlyDefTrue = "reqwest_dav = { version = \"=0.2.1\", default-features = true }"
    let f1 = rewriteTlsFamilyDepOf(onlyDefTrue, "reqwest_dav")
    @Assert(f1.contains("default-features = false"), true)
    @Assert(f1.contains("features = [\"rustls-tls\"]"), true)
    // #22-2：default-features = true + 已有 rustls-tls ⇒ 必须把 true 改成 false（旧实现直接跳过）
    let defTrueRustls = "reqwest_dav = { version = \"=0.2.1\", default-features = true, features = [\"rustls-tls\"] }"
    let f2 = rewriteTlsFamilyDepOf(defTrueRustls, "reqwest_dav")
    @Assert(f2.contains("default-features = false"), true)
    @Assert(f2.contains("default-features = true"), false)
    // #22-3：字符串形态的行尾注释必须保留在 `}` 之外，不能拼进内联表
    let withComment = "reqwest_dav = \"=0.2.1\" # webdav"
    let f3 = rewriteTlsFamilyDepOf(withComment, "reqwest_dav")
    @Assert(f3,
        "reqwest_dav = { version = \"=0.2.1\", default-features = false, features = [\"rustls-tls\"] } # webdav")
}

@Test
public func testApplyRulesTlsFamily(): Unit {
    let text = """
    [package]
    name = "demo"
    version = "0.1.0"

    [dependencies]
    serde = "1"
    reqwest_dav = "=0.2.1"
    """
    let res = applyCargoTomlRules(text)
    @Assert(res.afterText.contains("reqwest_dav = { version = \"=0.2.1\", default-features = false, features = [\"rustls-tls\"] }"), true)
    // 一趟之后幂等（028 不再 applied）
    let again = applyCargoTomlRules(res.afterText)
    var applied028: Int64 = 0
    for (o in again.outcomes) {
        if (o.id == "R2-PORT-028" && o.applied) {
            applied028 += 1
        }
    }
    @Assert(applied028, 0)
}

// ===== 025 插入位置判据：只许插进"除鸿蒙外所有平台"的段（0.39.211）=====

@Test
public func testSectionCoversAllDesktopsOf(): Unit {
    // 可承载：不限定平台的 not-ohos 段、not(any(android, ios, ohos)) 段
    @Assert(sectionCoversAllDesktopsOf("[target.'cfg(not(target_env = \"ohos\"))'.dependencies]"), true)
    @Assert(sectionCoversAllDesktopsOf("[target.'cfg(not(any(target_os = \"android\", target_os = \"ios\", target_env = \"ohos\")))'.dependencies]"), true)
    // 不可承载：linux-only（插进去会让 Windows/macOS 桌面丢掉插件）、ohos 段、普通段
    @Assert(sectionCoversAllDesktopsOf("[target.'cfg(all(target_os = \"linux\", not(target_env = \"ohos\")))'.dependencies]"), false)
    @Assert(sectionCoversAllDesktopsOf("[target.'cfg(target_os = \"windows\")'.dependencies]"), false)
    @Assert(sectionCoversAllDesktopsOf("[target.'cfg(target_env = \"ohos\")'.dependencies]"), false)
    @Assert(sectionCoversAllDesktopsOf("[dependencies]"), false)
}
