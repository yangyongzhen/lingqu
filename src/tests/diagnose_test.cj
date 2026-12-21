package lingqu.tests

import std.collection.*
import lingqu.port.*

/*
 * P4 第四刀（T4-7）单测：错误指纹库诊断、结构化补丁建议、六道闸校验器。
 * 全部纯函数（D-009）；编译闸/回归闸需 cargo 子进程，由命令层负责。
 */

@Test
public func testFingerprintLibraryShape(): Unit {
    // 指纹库非空且每条字段齐全；marker 是字面量子串（供 contains 匹配）
    let lib = fingerprintLibrary()
    @Assert(lib.size >= 10, true)
    for (fp in lib) {
        @Assert(fp.marker != "", true)
        @Assert(fp.rootCause != "", true)
        @Assert(fp.fix != "", true)
        @Assert(fp.patchKind == PK_RULE || fp.patchKind == PK_GUIDE, true)
    }
}

@Test
public func testDiagnoseLogHitsRuleFingerprints(): Unit {
    // 主路径：napi 缺依赖与 -lgcc_eh 两条 rule 档指纹（rule 档 → 建议重跑 t2h:port）
    // 注意日志行不要带其他指纹的 marker（如 unresolved import / linker ` 会交叉命中）
    let log = """
    error[E0432]: cannot find crate napi_ohos
      --> src-tauri/src/lib.rs:3:5
    note: required by `mobile_entry_point`
    error: cannot find -lgcc_eh
    """
    let hits = diagnoseLog(log)
    @Assert(hits.size, 2)
    var hasNapi = false
    var hasGcc = false
    for (d in hits) {
        if (d.fingerprint.id == "FP-001") {
            hasNapi = true
            @Assert(d.patchKind, PK_RULE)
            @Assert(d.ruleId, "R2-PORT-005")
            @Assert(d.evidence.contains("log:1"), true) // 证据行带日志行号
        }
        if (d.fingerprint.id == "FP-002") {
            hasGcc = true
        }
    }
    @Assert(hasNapi, true)
    @Assert(hasGcc, true)
}

@Test
public func testDiagnoseLogDeduplicatesPerFingerprint(): Unit {
    // 边界：同一指纹在日志里出现多次只报一次（取首行）
    let log = "cannot find crate napi_ohos\nagain: cannot find crate napi_ohos\n"
    let hits = diagnoseLog(log)
    var n = 0
    for (d in hits) {
        if (d.fingerprint.id == "FP-001") {
            n += 1
        }
    }
    @Assert(n, 1)
}

@Test
public func testDiagnosePrefersErrorLinesOverEarlierWarnings(): Unit {
    // 现场（0.39.187，HuLa 一键迁移）：靠前的 glib-sys **warning** 命中 FP-016，
    // 把真正的 51 个 nix/libc 错误盖掉，agent 被指去重复 patch wry/tao。
    let log = "warning: glib-sys@0.18.1: pkg-config has not been configured to support cross-compilation\n" +
        "error[E0308]: mismatched types\n  --> nix-0.26.4/src/macros.rs:252:26\n" +
        "error[E0425]: cannot find function `mq_open` in crate `libc`\n"
    let hits = diagnoseLog(log)
    var fp016 = false
    var fp026 = false
    for (d in hits) {
        if (d.fingerprint.id == "FP-016") {
            fp016 = true
        }
        if (d.fingerprint.id == "FP-026") {
            fp026 = true
        }
    }
    @Assert(fp016, false)
    @Assert(fp026, true)
    // 兜底：日志里**只有** warning 时仍要能命中（有些 marker 天然只出现在 warning 里）
    var fellBack = false
    for (d in diagnoseLog("warning: glib-sys@0.18.1: pkg-config has not been configured to support cross-compilation\n")) {
        if (d.fingerprint.id == "FP-016") {
            fellBack = true
        }
    }
    @Assert(fellBack, true)
}

@Test
public func testFingerprintNixLibcOnOhos(): Unit {
    // FP-026：nix/libc 不认识 OHOS —— 只报不写，给的是处置指引（别去改 libc 源码）
    let hits = diagnoseLog("error[E0425]: cannot find type `__fsword_t` in crate `libc`\n")
    @Assert(hits.size, 1)
    @Assert(hits[0].fingerprint.id, "FP-026")
    @Assert(hits[0].patchKind, PK_GUIDE)
    @Assert(hits[0].fingerprint.fix.contains("cargo tree"), true)
}

@Test
public func testDiagnoseLogNoHitReturnsEmpty(): Unit {
    // 错误路径：无关日志 → 空命中（长尾走 LLM，不硬凑）
    let hits = diagnoseLog("everything is fine\nnothing to see here\n")
    @Assert(hits.size, 0)
}

@Test
public func testPatchProposalsFromDiagnosis(): Unit {
    // rule 档 → 按 ruleId 映射目标文件并按文件去重；guide 档不生成
    let log = "cannot find crate napi_ohos\nerror: cannot find -lgcc_eh\n"
    let hits = diagnoseLog(log)
    let proposals = patchProposalsFromDiagnosis(hits)
    // FP-001 → Cargo.toml、FP-002 → rust-toolchain.toml：两个不同文件
    @Assert(proposals.size, 2)
    var files = ArrayList<String>()
    for (p in proposals) {
        files.add(p.file)
    }
    @Assert(files.contains("src-tauri/Cargo.toml"), true)
    @Assert(files.contains("src-tauri/rust-toolchain.toml"), true)
}

@Test
public func testGatesWhitelistAndSinglePoint(): Unit {
    // 第 1 闸：白名单外的文件拒；禁碰 .git/target/Cargo.lock
    var ps = ArrayList<PatchProposal>()
    ps.add(PatchProposal("../../.git/config", 1, 0, ""))
    var rep = checkGates(ps, 0, 0)
    @Assert(rep.passed, false)
    ps = ArrayList<PatchProposal>()
    ps.add(PatchProposal("src-tauri/Cargo.lock", 1, 0, ""))
    rep = checkGates(ps, 0, 0)
    @Assert(rep.passed, false)
    // 第 2 闸：一次只允许一个文件
    ps = ArrayList<PatchProposal>()
    ps.add(PatchProposal("src-tauri/Cargo.toml", 2, 0, ""))
    ps.add(PatchProposal("src/main.ts", 1, 0, ""))
    rep = checkGates(ps, 0, 0)
    @Assert(rep.passed, false)
    // 白名单内单文件 → 过
    ps = ArrayList<PatchProposal>()
    ps.add(PatchProposal("src-tauri/src/lib.rs", 4, 0, ""))
    rep = checkGates(ps, 0, 0)
    @Assert(rep.passed, true)
}

@Test
public func testGatesWhitelistRejectsTraversalAndBackslashBypass(): Unit {
    // #21：目录穿越与 Windows 反斜杠不能绕过白名单/禁区
    var ps = ArrayList<PatchProposal>()
    ps.add(PatchProposal("src/../../outside.rs", 1, 0, ""))
    @Assert(checkGates(ps, 0, 0).passed, false)
    ps = ArrayList<PatchProposal>()
    ps.add(PatchProposal("src/..\\.git\\config", 1, 0, ""))
    @Assert(checkGates(ps, 0, 0).passed, false)
    // 绝对路径 / 盘符路径拒
    ps = ArrayList<PatchProposal>()
    ps.add(PatchProposal("/etc/passwd", 1, 0, ""))
    @Assert(checkGates(ps, 0, 0).passed, false)
    ps = ArrayList<PatchProposal>()
    ps.add(PatchProposal("C:\\proj\\src-tauri\\src\\lib.rs", 1, 0, ""))
    @Assert(checkGates(ps, 0, 0).passed, false)
    // 合法 Windows 反斜杠相对路径归一化后放行；文件名里含 `..` 不是穿越段
    ps = ArrayList<PatchProposal>()
    ps.add(PatchProposal("src-tauri\\src\\lib.rs", 1, 0, ""))
    @Assert(checkGates(ps, 0, 0).passed, true)
    ps = ArrayList<PatchProposal>()
    ps.add(PatchProposal("src-tauri/src/a..b.rs", 1, 0, ""))
    @Assert(checkGates(ps, 0, 0).passed, true)
}

@Test
public func testGatesPlaceholderProposalSkipsEmptyPatchGateOnly(): Unit {
    // #17：诊断产出的预估提案（0 行占位）不能被空补丁闸恒拒
    let hits = diagnoseLog("cannot find crate napi_ohos\n")
    let proposals = patchProposalsFromDiagnosis(hits)
    @Assert(proposals.size, 1)
    @Assert(proposals[0].estimated, true)
    @Assert(checkGates(proposals, 0, 0).passed, true)
    // 真实 diff 的 (0,0) 仍被空补丁闸拒
    var real = ArrayList<PatchProposal>()
    real.add(PatchProposal("src-tauri/Cargo.toml", 0, 0, "FP-001"))
    @Assert(checkGates(real, 0, 0).passed, false)
    // 预估提案也不能绕过白名单闸
    var bad = ArrayList<PatchProposal>()
    bad.add(PatchProposal("src/../outside.rs", 0, 0, "FP-001", estimated: true))
    @Assert(checkGates(bad, 0, 0).passed, false)
}

@Test
public func testGatesStructureAndRounds(): Unit {
    // 第 3 闸：大段删除（>80 行）疑似整体重写，拒；空补丁拒
    var ps = ArrayList<PatchProposal>()
    ps.add(PatchProposal("src/ui.ts", 2, 120, ""))
    var rep = checkGates(ps, 0, 0)
    @Assert(rep.passed, false)
    ps = ArrayList<PatchProposal>()
    ps.add(PatchProposal("src/ui.ts", 0, 0, ""))
    rep = checkGates(ps, 0, 0)
    @Assert(rep.passed, false)
    // 第 4 闸：轮次超 8 或同指纹失败 ≥2 → 拒（哪怕补丁本身干净）
    ps = ArrayList<PatchProposal>()
    ps.add(PatchProposal("src-tauri/Cargo.toml", 1, 0, "FP-001"))
    rep = checkGates(ps, 9, 0)
    @Assert(rep.passed, false)
    rep = checkGates(ps, 2, 2)
    @Assert(rep.passed, false)
    // 正常轮次内 → 过
    rep = checkGates(ps, 3, 1)
    @Assert(rep.passed, true)
}

@Test
public func testGatesEmptyProposalsAreNotSilentlyGreen(): Unit {
    // #7：没有任何补丁提案时闸门不能静默 passed=true
    let empty = ArrayList<PatchProposal>()
    let rep = checkGates(empty, 0, 0)
    @Assert(rep.passed, false)
    @Assert(rep.failures.size > 0, true)
    var mentions = false
    for (f in rep.failures) {
        if (f.contains("空提案")) {
            mentions = true
        }
    }
    @Assert(mentions, true)
}

@Test
public func testFailLedgerCountsPerFingerprint(): Unit {
    // 同指纹失败计数累加；不同指纹分开计数
    let led = FailLedger()
    led.recordFail("FP-001")
    led.recordFail("FP-001")
    led.recordFail("FP-002")
    match (led.counts.get("FP-001")) {
        case Some(v) => @Assert(v, 2)
        case None => @Assert(true, false)
    }
    match (led.counts.get("FP-002")) {
        case Some(v) => @Assert(v, 1)
        case None => @Assert(true, false)
    }
    @Assert(led.rounds, 3)
}

@Test
public func testDiagnoseSignMaterialFingerprints(): Unit {
    // 0.39.9 实测的两条 hvigor 签名失败信号：包名不一致（00303074）/ 材料文件不存在（00303107）
    // 注意（AGENTS §4-28）：仓颉多行字符串必须以换行开头，且串内反斜杠仍是转义
    let mismatch = """
    hvigor ERROR: Failed :entry:default@SignHap...
    > hvigor ERROR: 00303074 Configuration Error
    The bundleName in app.json5/hvigorfile.ts does not match the bundleName in the generated SigningConfigs.
    """
    let hits = diagnoseLog(mismatch)
    var found = false
    for (d in hits) {
        if (d.fingerprint.id == "FP-018") {
            found = true
            @Assert(d.patchKind, PK_GUIDE)              // 涉及 DevEco 登录 → guide 档，不自动改
            @Assert(d.fingerprint.fix.contains("DevEco"), true)
            @Assert(d.evidence.contains("00303074"), true)
        }
    }
    @Assert(found, true)
    // 材料缺文件那条
    let missing = "hvigor ERROR 00303107 Configuration Error: Invalid storeFile value."
    var found2 = false
    for (d in diagnoseLog(missing)) {
        if (d.fingerprint.id == "FP-019") {
            found2 = true
        }
    }
    @Assert(found2, true)
}

@Test
public func testFingerprintHvigorDevEcoStudioScriptHook(): Unit {
    // 0.39.51（juCang 实测）：hvigor 报 00308018 时，日志里真正的 trace 是
    // hvigorfile 的 tauri 钩子在跑 dev 专用脚本 → 读不到 dev server 的 addr 文件 → panic。
    // 这条与签名/代码无关，必须能被指纹一次说清（否则 agent 会反复烧轮次去查）
    let log = "thread 'main' panicked: failed to read missing addr file C:\\Users\\x\\AppData\\Local\\Temp\\com.dicing.jucang-server-addr\n" +
        "Command failed: cargo tauri ohos dev-eco-studio-script --target aarch64\n" +
        "> hvigor ERROR: Error Code: 00308018 Unknown Error"
    let hits = diagnoseLog(log)
    var found = false
    for (d in hits) {
        if (d.fingerprint.id == "FP-020") {
            found = true
            @Assert(d.fingerprint.rootCause.contains("dev-eco-studio-script"), true)
            @Assert(d.fingerprint.fix.contains("hvigorfile"), true)
            @Assert(d.fingerprint.patchKind, PK_GUIDE)
        }
    }
    @Assert(found, true)
    // HAP 闸也要能把这条翻成人话（同一套判定，报告与 ⑤ 屏第一眼可读）
    let hint = hapSignHint(log)
    @Assert(hint.contains("00308018"), true)
    @Assert(hint.contains("server-addr"), true)
    @Assert(hint.contains("hvigorfile"), true)
    // 不相干的日志别乱报（这里没有 00308018 / dev 脚本的痕迹）
    @Assert(hapSignHint("hvigor BUILD SUCCESSFUL").size, 0)
}
