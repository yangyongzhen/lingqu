package lingqu.tests

import lingqu.*
import lingqu.port.*
import lingqu.verify.*
import std.collection.*
import std.fs.*

/*
 * 0.39.115 单测：改造规则清单的**同源校验**（纯函数 + 读真实源码/文档，D-009）。
 *
 * 为什么需要它：17 条规则的编号原先只以 `RuleOutcome("R2-PORT-0xx")` 字面量散在 6 个文件里，
 * 没有任何地方能回答"一共几条"——于是 README 写 16 条、`docs/AI自进化飞轮.md` 写 16 条、
 * `docs/需求追踪.md` 写 15 条，三种说法并存（§4-166 同族：同一份知识写两处、只靠纪律必然漂）。
 *
 * 现在 `src/port/rules.cj` 是唯一清单，这里把它三类读者都钉住：
 *   清单 ↔ 源码构造点（双向：漏登记、漏实现、改成动态编号都红）
 *   清单 ↔ 诊断建议（`diagnose.cj` 里点名的规则必须真的存在）
 *   清单 ↔ 门面文档（README / 飞轮的编号范围与条数）
 *
 * 诚实的边界：只保证「有几条、编号连续、四处的编号对得上」，
 * **不保证规则行为对**——那只能靠 5 个样本的真机迁移验收。
 */

/** 规则构造点只可能出现在这几个文件里（`src/port/rules.cj` 自己是清单，刻意不在其中） */
func ruleSourceFilesOf(): Array<String> {
    return [
        "src/port/port.cj",
        "src/port/toolchain.cj",
        "src/port/shim.cj",
        "src/port/resolve.cj",
        "src/port/hvigor.cj",
        "src/port/arkts.cj",
        "src/port/ohos_startup.cj",
        "src/port/windows.cj",
        "src/port/ohos_gate.cj",
        "src/port/desktop_api.cj",
        "src/main.cj"
    ]
}

/** 缺口拼成一行，失败时能直接看出缺哪几条 */
func gapsTextOf(gaps: ArrayList<String>): String {
    var s = ""
    for (g in gaps) {
        if (s.size > 0) {
            s += "；"
        }
        s += g
    }
    return s
}

/** 扫一份源码文件里的 `RuleOutcome(...)` 构造点：返回编号清单 + 认不出的行 */
func scanRuleConstructsOf(path: String, scanned: ArrayList<String>, unparsed: ArrayList<String>): Unit {
    let lines = String.fromUtf8(File.readFrom(path)).split("\n")
    for (line in lines) {
        if (!line.contains("RuleOutcome(")) {
            continue
        }
        let id = ruleIdFromConstructLine(line)
        if (id.size == 0) {
            unparsed.add("${path}: ${line.trimAscii()}")
            continue
        }
        scanned.add(id)
    }
}

@Test
public func testPortRuleNumberingIsContiguous(): Unit {
    let ids = portRuleIds()
    // 编号必须连号无重复（`001..NNN`）——空位会让"第 N 条"这类说法永久失真
    @Assert(ruleNumberingTextOf(ids), "")
    @Assert(portRuleCount(), ids.size)
    // 范围串必须由清单首尾算出：`R2-PORT-001…017`
    @Assert(portRuleRangeTextOf(), "R2-PORT-001…" + pad3Of(ids.size))
}

@Test
public func testRuleIdParsingCoversBothRealForms(): Unit {
    // 字面量形态（16 条规则）
    @Assert(ruleIdFromConstructLine("    var o1 = RuleOutcome(\"R2-PORT-001\", false, \"\", \"\", \"\")"),
        "R2-PORT-001")
    // 常量形态（015 就是这么写的）
    @Assert(ruleIdFromConstructLine("    var o = RuleOutcome(HVIGOR_HOOK_RULE_ID, false, \"\", \"\", \"\")"),
        "R2-PORT-015")
    // 非构造行 → 空串（不是"没编号"，是"这行不该被算"）
    @Assert(ruleIdFromConstructLine("    o.applied = true"), "")
    // 动态编号（以后有人写 `RuleOutcome(someVar, …)`）→ 空串，调用方据此判红，不许静默放过
    @Assert(ruleIdFromConstructLine("    var o = RuleOutcome(ruleIdOf(i), false, \"\", \"\", \"\")"), "")
    // 裸前缀不是编号（仓里真有 `R2-PORT-*` 这种写法）→ 不许切出垃圾串
    @Assert(r2PortIdFrom("* 现有 R2-PORT-* 规则就能修", "* 现有 R2-PORT-* 规则就能修".indexOf("R2-PORT-").getOrThrow()), "")
}

@Test
public func testPad3Of(): Unit {
    @Assert(pad3Of(7), "007")
    @Assert(pad3Of(17), "017")
    @Assert(pad3Of(123), "123")
}

@Test
public func testSourceConstructsMatchRegistry(): Unit {
    let scanned = ArrayList<String>()
    let unparsed = ArrayList<String>()
    for (f in ruleSourceFilesOf()) {
        scanRuleConstructsOf(f, scanned, unparsed)
    }
    // 认不出的构造行 = 判据守不住（以后改成动态编号，这条会红而不是静默通过）
    @Assert(gapsTextOf(unparsed), "")
    // 双向差集：清单有而源码没有（漏实现）、源码有而清单没登记（漏登记）
    @Assert(ruleDriftTextOf(scanned, portRuleIds()), "")
}

@Test
public func testDiagnoseAdviceRefersToKnownRules(): Unit {
    let text = String.fromUtf8(File.readFrom("src/port/diagnose.cj"))
    let ids = ruleIdsInTextOf(text)
    // 诊断建议里不点名任何规则 = 这份判据其实没在查东西（假绿，§4-136 同族）
    @Assert(ids.size > 0)
    let unknown = ArrayList<String>()
    for (id in ids) {
        if (!portRuleKnownOf(id)) {
            unknown.add(id)
        }
    }
    @Assert(gapsTextOf(unknown), "")
}

@Test
public func testFacadeDocsStateSameRangeAndCount(): Unit {
    let count = portRuleCount()
    let range = portRuleRangeTextOf()
    let gaps = ArrayList<String>()
    for (doc in ["README.md", "docs/AI自进化飞轮.md"]) {
        let text = String.fromUtf8(File.readFrom(doc))
        if (!text.contains(range)) {
            gaps.add("${doc} 没写规则编号范围 ${range}")
        }
        if (!text.contains("${count} 条")) {
            gaps.add("${doc} 没写规则条数 ${count} 条")
        }
        // 旧口径残留：条数变了却只改了别处，文档里会剩下上一个数字
        if (text.contains("${count - 1} 条规则")) {
            gaps.add("${doc} 还写着旧条数 ${count - 1} 条规则")
        }
    }
    @Assert(gapsTextOf(gaps), "")
}

@Test
public func testTitleLookupFallsBackToEmpty(): Unit {
    @Assert(portRuleTitleOf("R2-PORT-001").size > 0)
    // 查不到返回空串（不编造、不抛）——调用方好判断
    @Assert(portRuleTitleOf("R2-PORT-999"), "")
    // 只报不写的规则必须也在清单里（017 是这一类）
    let detectOnly = portDetectOnlyRuleIdsOf()
    @Assert(detectOnly.size > 0)
    for (id in detectOnly) {
        @Assert(portRuleKnownOf(id))
    }
}

/*
 * R2-PORT-018：音频族移出 OHOS（0.39.178）。
 *
 * 现场（HuLa 真机实测，用户点破）：`alsa-sys ← alsa ← cpal ← tauri-plugin-mic-recorder / rodio`，
 * 鸿蒙没有 ALSA，而 target_os 也是 linux ⇒ 这条链被拉进交叉编译图。deps 侧 R2-DEPS-017 只给建议，
 * **没人机械执行**，于是每轮都靠 agent 手改。这里钉住三件事：挪得对、幂等、原因可读。
 */
@Test
public func testAudioFamilyRuleMovesDepsIntoNotOhosSection(): Unit {
    let toml = "[package]\nname = \"hula\"\n\n[dependencies]\ncpal = \"0.15\"\ntauri = \"2\"\n\n[profile.release]\nopt-level = \"s\"\n"
    let res = applyCargoTomlRules(toml)
    var found = false
    for (o in res.outcomes) {
        if (o.id == "R2-PORT-018") {
            found = true
            // 有音频依赖 ⇒ 必须真动手，且 note 说清"调用点还要 cfg 门控"
            @Assert(o.applied)
            @Assert(o.note.contains("音频族"))
        }
    }
    @Assert(found)
    @Assert(res.afterText.contains("[target.'cfg(not(target_env = \"ohos\"))'.dependencies]"))
    @Assert(res.afterText.contains("cpal = \"0.15\""))
    // `[profile.release]` 必须还在（段插在它之前，不能把尾段顶掉）
    @Assert(res.afterText.contains("[profile.release]"))
}

@Test
public func testAudioFamilyRuleIsIdempotent(): Unit {
    let toml = "[dependencies]\ncpal = \"0.15\"\n\n[profile.release]\nopt-level = \"s\"\n"
    let once = applyCargoTomlRules(toml)
    let twice = applyCargoTomlRules(once.afterText)
    // 第二次不该再挪（已在 not-ohos 段里的行不算待挪）
    @Assert(once.afterText == twice.afterText)
}

@Test
public func testAudioFamilyRuleNoopWhenNoAudioDeps(): Unit {
    let toml = "[dependencies]\ntauri = \"2\"\n\n[profile.release]\nopt-level = \"s\"\n"
    let res = applyCargoTomlRules(toml)
    for (o in res.outcomes) {
        if (o.id == "R2-PORT-018") {
            @Assert(!o.applied)
        }
    }
    @Assert(!res.afterText.contains("not(target_env = \"ohos\")"))
}

/*
 * 平台缺口判据（0.39.178）：音频族是「鸿蒙压根没这能力」，按 D-020 记 limit 并写明原因；
 * 其它符号不许被误判成缺口（否则会把"我们没做"伪装成"平台限制"，§4-191）。
 */
@Test
public func testPlatformLimitReasonOnlyCoversAudioFamily(): Unit {
    @Assert(platformLimitReasonOf("cpal::Device").contains("ALSA"))
    @Assert(platformLimitReasonOf("tauri_plugin_mic_recorder::init").size > 0)
    @Assert(platformLimitReasonOf("rodio::OutputStream").size > 0)
    // 不是已知缺口 ⇒ 空串（调用方据此判 fail，别宽恕）
    @Expect(platformLimitReasonOf("rfd::FileDialog"), "")
    @Expect(platformLimitReasonOf("tauri_plugin_opener"), "")
    @Expect(platformLimitReasonOf(""), "")
}

// R2-PORT-020（0.39.187）：桌面专属依赖段（not(any(android,ios))）把 OHOS 也圈了进来。
// 现场：`screenshots ← libwayshot ← nix 0.26.4` 在 OHOS 上 libc 缺 `__fsword_t`/`mq_open` ⇒ 47 个 E0308。
@Test
public func testDesktopOnlyTargetSectionExcludesOhos(): Unit {
    let src = "[dependencies]\ntauri = \"2\"\n\n" +
        "[target.'cfg(not(any(target_os = \"android\", target_os = \"ios\")))'.dependencies]\n" +
        "screenshots = \"0.8.10\"\ntauri-plugin-autostart = \"2\"\n\n[features]\na = []\n"
    let res = applyCargoTomlRules(src)
    @Assert(res.afterText.contains("target_env = \"ohos\""), true)
    @Assert(res.afterText.contains("screenshots"), true)
    var sawRule = false
    for (o in res.outcomes) {
        if (o.id == "R2-PORT-020") {
            @Assert(o.applied, true)
            sawRule = true
        }
    }
    @Assert(sawRule, true)
    // 幂等：再跑一遍不再 applied
    let again = applyCargoTomlRules(res.afterText)
    @Assert(again.appliedCount(), 0)

    // 双引号串（内层引号在 TOML 里是 `\"` 转义）⇒ 插入的也必须是 `\"ohos\"`，
    // 写成裸 `"ohos"` 会把 cfg 串提前截断、cargo 直接报 parse error（2026-12-06 实测）
    let quoted = "[dependencies]\ntauri = \"2\"\n\n" +
        "[target.\"cfg(not(any(target_os = \\\"android\\\", target_os = \\\"ios\\\")))\".dependencies]\n" +
        "screenshots = \"0.8.10\"\n"
    let resQ = applyCargoTomlRules(quoted)
    @Assert(resQ.afterText.contains("target_os = \\\"ios\\\", target_env = \\\"ohos\\\""), true)
    // 反例：被改写的那行不许出现裸引号（R2-PORT-005 另会注入单引号段，那是合法的，不能拿整篇判）
    @Assert(resQ.afterText.contains("target_os = \\\"ios\\\", target_env = \"ohos\""), false)

    // 不误伤：只排除 android 的段（`cfg(target_os = "android")`）与已收窄的段都不动
    let untouched = "[dependencies]\ntauri = \"2\"\n\n[target.\"cfg(target_os = \"android\")\".dependencies]\njni = \"0.21\"\n"
    let res2 = applyCargoTomlRules(untouched)
    @Assert(res2.afterText.contains("not(any(android"), false)
    let done = "[target.'cfg(not(any(target_os = \"android\", target_os = \"ios\", target_env = \"ohos\")))'.dependencies]\nscreenshots = \"0.8.10\"\n"
    let res3 = applyCargoTomlRules(done)
    @Assert(res3.afterText.contains("target_env = \"ohos\""), true)
    @Assert(res3.afterText.contains("\"ohos\", target_env"), false)
}

/*
 * R2-PORT-019（0.39.186 新增，0.39.187 收窄）：not-ohos 段作用域检查。
 *
 * 现场（HuLa 白屏真因）：`[target.'cfg(not(target_env = "ohos"))'.dependencies]` 被插进
 * `[dependencies]` 中间 ⇒ 它后面的普通依赖全变成"非鸿蒙"作用域，鸿蒙侧少编一批 crate。
 *
 * 收窄原因（0.39.187 实测）：第一版只看"`[dependencies]` 之后有没有 target 段头"，
 * 而**上游工程的正常布局就是这样**（HuLa 自带 android/ios/linux/macos/windows 五段），
 * 于是每跑一次 port 都会给出错误的处置指令。现在只判 not-ohos 那一段的**段体内容**。
 */
@Test
public func testCargoSectionScopeCheckFlagsTargetInsideDependencies(): Unit {
    // 坏：not-ohos 段里混进了本该属于 [dependencies] 的普通依赖
    let bad = "[dependencies]\ntauri = \"2\"\n[target.'cfg(not(target_env = \"ohos\"))'.dependencies]\n" +
        "foo = \"1\"\nbar = \"2\"\n[features]\na = []\n"
    let res = applyCargoTomlRules(bad)
    var flagged = false
    for (o in res.outcomes) {
        if (o.id == "R2-PORT-019" && o.note.contains("不属于音频族")) {
            flagged = true
        }
    }
    @Assert(flagged, true)

    // 上游标准布局：`[dependencies]` 后面跟工程自带的 target 段 ⇒ 不许误报（0.39.187 的回归点）
    let upstream = "[dependencies]\ntauri = \"2\"\n\n[target.\"cfg(any(target_os = \\\"android\\\", " +
        "target_os = \\\"ios\\\"))\".dependencies]\njni = \"0.21\"\n\n[target.\"cfg(target_os = \\\"windows\\\")\".dependencies]\n" +
        "windows = \"0.62\"\n\n[features]\na = []\n"
    let res2 = applyCargoTomlRules(upstream)
    for (o in res2.outcomes) {
        if (o.id == "R2-PORT-019") {
            @Assert(o.note.contains("不属于音频族"), false)
        }
    }

    // 我们的正常产物：not-ohos 段里只有音频族 ⇒ 不报
    let good = "[dependencies]\ntauri = \"2\"\n\n# OHOS 无 ALSA\ntarget_placeholder = \"0\"\n" +
        "[target.'cfg(not(target_env = \"ohos\"))'.dependencies]\nrodio = \"0.22.2\"\n" +
        "tauri-plugin-mic-recorder = \"2\"\n\n[features]\na = []\n"
    let res3 = applyCargoTomlRules(good)
    for (o in res3.outcomes) {
        if (o.id == "R2-PORT-019") {
            @Assert(o.note.contains("不属于音频族"), false)
            @Assert(o.note.contains("作用域正常"), true)
        }
    }
}

/**
 * 回归：**"说 applied"就必须有写回分支**（2026-12-10 干净 HuLa 实测）。
 *
 * 现场：`R2-PORT-024`（配置加载并入内嵌 yaml 分支）的纯函数 `embeddedConfigForOhos` 与
 * `reapplyResDirConfigOf` 都在，决策里也写着
 * `applied | 把 2 处 android 分支的 cfg 扩到 ohos`，可 `configuration.rs` **一个字节没动**
 * （mtime 还是导出时刻）——因为 `src/main.cj` 的 apply 段落里根本没有
 * `o.id == "R2-PORT-024"` 这条写回分支。后果是真机启动即闪退：
 * 鸿蒙上照旧走 `resource_dir()` → `ConfigError::NotFound("resource not find: unknown path")`
 * → panic → 因为工程 `panic = "abort"` 变成 SIGABRT
 * （`LastFatalMessage:[OnSurfaceCreated] crash occured on callback`）。
 *
 * 这三条（022/023/024）都是"目标文件靠扫描发现"的规则，写回必须按 `o.id` 分支落盘，
 * 所以这里直接钉住：**三个 id 在 `src/main.cj` 里都必须出现 `o.id == "<ID>"`**。
 * 判据：新增同类规则时先加分支再改 `applied`，否则落档会再次自造"已完成"。
 */
@Test
public func testDiscoveredRsRulesHaveWriteBackBranches(): Unit {
    let mainSrc = String.fromUtf8(File.readFrom("src/main.cj"))
    let ids = ["R2-PORT-022", "R2-PORT-023", "R2-PORT-024"]
    for (id in ids) {
        @Assert(mainSrc.contains("o.id == \"${id}\""), true)
    }
    // 024 的落点必须走**与判据同一个**目标函数：另写一套会挑到 markdown_command.rs
    @Assert(mainSrc.contains("resDirConfigTargetOf("), true)
    @Assert(mainSrc.contains("reapplyResDirConfigOf("), true)
}
