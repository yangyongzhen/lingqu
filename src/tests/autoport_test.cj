package lingqu.tests

import lingqu.*
import std.collection.*

/*
 * AI 自动迁移编排层的纯函数单测（0.37.0）。
 *
 * 这一层的价值在**约束 agent 的行为**，所以断言都钉在"它不许怎么干"上：
 *   · 任务书必须说清"你是执行者不是顾问"（不然模型给完建议就停下等人）
 *   · 必须给出可复制的工具路径与"判断只认落档"
 *   · 停滞判定不许把"刚开始"误判成卡住
 */

func mkAutoRow(step: String, ran: Bool, ok: Bool, note: String): MigrateRow {
    let r = MigrateRow()
    r.step = step
    r.title = taskStepTitle(step)
    r.ran = ran
    r.ok = ok
    r.note = note
    return r
}

@Test
public func testDirectiveTellsAgentToActNotAdvise(): Unit {
    let inp = AutoPortInput()
    inp.project = "habit-tree"
    inp.projectDir = "E:/test/rust/habit-tree"
    inp.cliPath = "C:/lingqu/lingqu-cli.exe"
    inp.device = true
    let d = buildAutoPortDirective(inp)
    // ① 执行者定位（这是本轮的方向性要求，绝不能软）
    @Assert(d.contains("执行者，不是顾问"), true)
    @Assert(d.contains("不要输出"), true)
    // ② 工具路径可复制
    @Assert(d.contains("C:/lingqu/lingqu-cli.exe resume --path ."), true)
    @Assert(d.contains("--apply"), true)
    // ③ 判定只认落档
    @Assert(d.contains("判断只认落档"), true)
    @Assert(d.contains(".lingqu/"), true)
    // ④ 工作循环 / 修法上限 / 升级
    @Assert(d.contains("最多试 2 种不同修法"), true)
    @Assert(d.contains("lingqu-decision"), true)
    // ⑤ 纪律：平台限制不算失败、未验证不算通过
    @Assert(d.contains("平台限制 ≠ 失败"), true)
    @Assert(d.contains("未验证 ≠ 通过"), true)
    // ⑥ 有真机时要求跑 deploy/verify
    @Assert(d.contains("deploy"), true)
}

@Test
public func testDirectiveDegradesWhenNoCliOrDevice(): Unit {
    let inp = AutoPortInput()
    inp.project = "x"
    inp.projectDir = "E:/x"
    // 找不到 CLI 时不能写一条假的绝对路径
    inp.cliPath = ""
    inp.device = false
    let d = buildAutoPortDirective(inp)
    @Assert(d.contains("lingqu-cli resume --path ."), true)
    @Assert(d.contains("不在 PATH"), true)
    // 没真机：明确让它跳过，并且**不许**把跳过当失败
    @Assert(d.contains("跳过 deploy/verify"), true)
    @Assert(d.contains("别当成失败"), true)
}

@Test
public func testDirectiveCarriesBudgetAndState(): Unit {
    let inp = AutoPortInput()
    inp.project = "x"
    inp.projectDir = "E:/x"
    inp.budget = 12
    inp.minutes = 15
    inp.stateLines = "扫描分析｜通过｜R=24"
    let d = buildAutoPortDirective(inp)
    @Assert(d.contains("12 轮"), true)
    @Assert(d.contains("15 分钟"), true)
    // 当前落档要带进去，免得它从零开始重复跑
    @Assert(d.contains("扫描分析｜通过｜R=24"), true)
}

@Test
public func testStallDetectionNeedsEnoughIdenticalSamples(): Unit {
    let h = ArrayList<String>()
    // 样本不足：不许判卡住（刚开始那几次落档本来就一样）
    @Assert(isStalled(h, 3), false)
    h.add("a")
    h.add("a")
    @Assert(isStalled(h, 3), false)
    h.add("a")
    @Assert(isStalled(h, 3), true)
    // 一变就不算卡住
    let h2 = ArrayList<String>()
    h2.add("a")
    h2.add("a")
    h2.add("b")
    @Assert(isStalled(h2, 3), false)
    // 空签名不当卡住依据（读盘失败时宁可不报）
    let h3 = ArrayList<String>()
    h3.add("")
    h3.add("")
    h3.add("")
    @Assert(isStalled(h3, 3), false)
    // 边界：window<=1 永远 false
    @Assert(isStalled(h2, 1), false)
}

@Test
public func testSnapshotChangesWhenStepChanges(): Unit {
    let rows = ArrayList<MigrateRow>()
    rows.add(mkAutoRow("scan", true, true, "R=24"))
    rows.add(mkAutoRow("build", false, false, ""))
    let s1 = autoportSnapshot(rows)
    @Assert(s1.contains("scan:ok"), true)
    @Assert(s1.contains("build:none"), true)
    // 落档一变，签名必须跟着变（否则停滞判定会把"推进了"当成"没动"）
    rows.add(mkAutoRow("build", true, false, "exit=101"))
    let s2 = autoportSnapshot(rows)
    @Assert(s1 == s2, false)
    @Assert(s2.contains("build:bad"), true)
}

@Test
public func testSnapshotWithAgentActivityBreaksTie(): Unit {
    // 0.39.8：落档一动不动但 agent 在干活（trace 在长）时，**不许**判成绕圈。
    // 0.39.7 端到端实测：分钟级交叉编译期间落档自然不变，连续 6 次轮询就报
    // 「AI 好像在绕圈」，把正在干活的代理判死。
    let rows = ArrayList<MigrateRow>()
    rows.add(mkAutoRow("scan", true, true, "R=24"))
    rows.add(mkAutoRow("build", false, false, ""))
    // 老快照（只落档）→ 三次一样 = 卡住
    let old = autoportSnapshot(rows)
    @Assert(isStalled(threeOf(old), 3), true)
    // 带 agent 活动量：trace 在长 → 签名跟着变 → 不算卡住
    let h = ArrayList<String>()
    h.add(autoportSnapshotWith(rows, 10))
    h.add(autoportSnapshotWith(rows, 12))
    h.add(autoportSnapshotWith(rows, 15))
    @Assert(isStalled(h, 3), false)
    // 取不到 trace（负数）→ 退化成只看落档
    @Assert(autoportSnapshotWith(rows, -1), old)
    // trace 也不动了 = 真的没动静 → 仍判卡住
    let flat = ArrayList<String>()
    flat.add(autoportSnapshotWith(rows, 20))
    flat.add(autoportSnapshotWith(rows, 20))
    flat.add(autoportSnapshotWith(rows, 20))
    @Assert(isStalled(flat, 3), true)
}

@Test
public func testDirectiveHasCrossCompilePrerequisites(): Unit {
    // 0.39.7 实测：m3u8dl-tauri 的 .cargo/config.toml 有 target 段但缺 [env]，
    // ring 的 cc-rs 退回宿主 cc → build 落档 exitCode=101。任务书必须把这条写成硬前置。
    let inp = AutoPortInput()
    inp.project = "lingqu-probe-app"
    inp.projectDir = "/tmp/lingqu-probe-app"
    inp.cliPath = "/opt/lingqu-cli"
    inp.budget = 40
    inp.minutes = 40
    let d = buildAutoPortDirective(inp)
    @Assert(d.contains("CC_aarch64_unknown_linux_ohos"), true)
    @Assert(d.contains("cc-rs"), true)
    @Assert(d.contains(".cargo/config.toml"), true)
    // 回滚纪律也要写上（只回滚 Cargo.toml 会把 build 打回失败态）
    @Assert(d.contains("别只回滚"), true)
}

/** 造一份"三次相同"的历史，给停滞判定用 */
func threeOf(sig: String): ArrayList<String> {
    let h = ArrayList<String>()
    h.add(sig)
    h.add(sig)
    h.add(sig)
    return h
}

@Test
public func testAutoportVerdictStates(): Unit {
    let empty = ArrayList<MigrateRow>()
    @Assert(autoportVerdict(empty, false, false), "还没开始")

    let rows = ArrayList<MigrateRow>()
    rows.add(mkAutoRow("scan", true, true, "R=24"))
    let bad = mkAutoRow("build", true, false, "exit=101")
    rows.add(bad)
    // 进行中：说的是"正在处理哪一步"
    @Assert(autoportVerdict(rows, false, false).contains("正在处理"), true)
    // 结束（AI 回合已收）：说的是"停在哪"
    @Assert(autoportVerdict(rows, true, false).contains("停在"), true)

    // 停滞优先于其它结论（人要第一时间知道它绕圈了）
    @Assert(autoportVerdict(rows, false, true).contains("绕圈"), true)

    // 跳过不算失败
    let sk = ArrayList<MigrateRow>()
    sk.add(mkAutoRow("scan", true, true, "R=24"))
    let d = mkAutoRow("deploy", false, false, "")
    d.skipped = "未连接真机"
    sk.add(d)
    let v = autoportVerdict(sk, true, false)
    @Assert(v.contains("跳过"), true)
    @Assert(v.contains("停在"), false)
}

@Test
public func testEscalationLine(): Unit {
    @Assert(escalationLine(true, false, 30).contains("没有变化"), true)
    @Assert(escalationLine(false, true, 40).contains("40 分钟"), true)
    @Assert(escalationLine(false, false, 40), "")
}

/**
 * 0.39.41：**活干完了不许喊"绕圈"**（用户实测：迁移全绿、报告已生成，
 * 界面还在说「AI 连续 20 次轮询落档没有变化，建议点「停止」」）。
 *
 * 三条判据：① 全部步骤有结论 ⇒ `autoportAllConcluded` 为真；
 * ② 此时 `escalationLineFor(..., finished=true)` 必须返回空串（不叫人）；
 * ③ 跳过也算"有结论"（没插设备的真机步骤不该拖着不让判完工）。
 */
@Test
public func testAllConcludedSuppressesStall(): Unit {
    // 三步全通过
    let allOk = ArrayList<MigrateRow>()
    allOk.add(mkAutoRow("scan", true, true, "R=24"))
    allOk.add(mkAutoRow("build", true, true, "exit=0"))
    allOk.add(mkAutoRow("hap", true, true, "signed=true"))
    @Assert(autoportConcludedCount(allOk), 3)
    @Assert(autoportAllConcluded(allOk), true)

    // 通过 + 明确跳过（未连接真机）也算全部有结论
    let withSkip = ArrayList<MigrateRow>()
    withSkip.add(mkAutoRow("scan", true, true, "R=24"))
    let dp = mkAutoRow("deploy", false, false, "")
    dp.skipped = "未连接真机"
    withSkip.add(dp)
    @Assert(autoportDoneCount(withSkip), 1)
    @Assert(autoportConcludedCount(withSkip), 2)
    @Assert(autoportAllConcluded(withSkip), true)

    // 还有一步没跑 → 不算完工
    let notYet = ArrayList<MigrateRow>()
    notYet.add(mkAutoRow("scan", true, true, "R=24"))
    notYet.add(mkAutoRow("build", false, false, ""))
    @Assert(autoportConcludedCount(notYet), 1)
    @Assert(autoportAllConcluded(notYet), false)

    // 空行表不能当成"完工"（否则刚开跑就不判停滞了）
    let empty = ArrayList<MigrateRow>()
    @Assert(autoportAllConcluded(empty), false)

    // 完工 ⇒ 升级文案必须为空（哪怕 stalled 传了 true）
    @Assert(escalationLineFor(true, false, 30, true), "")
    @Assert(escalationLineFor(false, true, 50, true), "")
    // 没完工时行为不变
    @Assert(escalationLineFor(true, false, 30, false).contains("没有变化"), true)
}

@Test
public func testStatePushSigKeepsWindow(): Unit {
    let st = AutoPortState()
    st.reset("E:/x", "x", 10, 20)
    @Assert(st.active, true)
    // 推 window 条数再多推 5 条：窗口只保留最后 AUTOPORT_STALL_POLLS 条。
    // 用常量驱动（0.39.6 把阈值 6 → 20，硬编码条数的用例会假红）
    let pushes = AUTOPORT_STALL_POLLS + 5
    for (i in 0..pushes) {
        st.pushSig("sig${i}")
    }
    @Assert(Int64(st.history.size), AUTOPORT_STALL_POLLS)
    @Assert(st.history[Int64(st.history.size) - 1], "sig${pushes - 1}")
    @Assert(st.polls, pushes)
    st.stop()
    @Assert(st.active, false)
}

/* ---------- 半自动作用域（0.37.0：左侧各屏「🤖 交给 AI」与一键迁移共用一套引擎）---------- */

@Test
public func testScopeTitlesAndFullFlag(): Unit {
    @Assert(autoPortScopeTitle("port"), "规则改造")
    @Assert(autoPortScopeTitle("build"), "交叉编译")
    @Assert(autoPortScopeTitle("all"), "全流程")
    @Assert(autoPortScopeTitle(""), "全流程")
    @Assert(isFullScope("all"), true)
    @Assert(isFullScope(""), true)
    @Assert(isFullScope("port"), false)
}

@Test
public func testHalfAutoDirectiveScopesToOneStep(): Unit {
    let inp = AutoPortInput()
    inp.project = "habit-tree"
    inp.projectDir = "E:/test/rust/habit-tree"
    inp.cliPath = "C:/lingqu/lingqu-cli.exe"
    inp.device = true
    inp.scope = "port"
    let d = buildAutoPortDirective(inp)
    // 标题与范围都要点明"只做这一步"
    @Assert(d.contains("半自动"), true)
    @Assert(d.contains("规则改造"), true)
    @Assert(d.contains("只做"), true)
    // 收尾条件：读完落档 → 改代码 → 跑 build 验证 → 停下
    @Assert(d.contains(".lingqu/scan/"), true)
    @Assert(d.contains(".lingqu/deps/"), true)
    @Assert(d.contains("build --path ."), true)
    // 关键约束：做完就停，不许顺手做后面几步
    @Assert(d.contains("做完就停"), true)
    @Assert(d.contains("不要顺手把后面的步骤也做了"), true)
    // 仍然是"执行者不是顾问"
    @Assert(d.contains("执行者，不是顾问"), true)
}

@Test
public func testFullAutoDirectiveHasNoHalfAutoClause(): Unit {
    let inp = AutoPortInput()
    inp.project = "x"
    inp.projectDir = "E:/x"
    inp.scope = "all"
    let d = buildAutoPortDirective(inp)
    @Assert(d.contains("全流程"), true)
    // 全自动不该出现"做完就停"（那是半自动的约束，出现就说明两档混了）
    @Assert(d.contains("做完就停"), false)
}

@Test
public func testKickoffStaysShortAndPointsAtFile(): Unit {
    // 0.37.2 的教训：任务书整段单帧发不进去（4.4KB 被静默丢弃），改为落文件 + 短 kickoff。
    // 这条断言钉住"短"——否则等于把问题搬回去。
    let k = buildAutoPortKickoff("E:/x/.lingqu/autoport-directive.md")
    @Assert(k.contains("E:/x/.lingqu/autoport-directive.md"), true)
    @Assert(k.contains("read"), true)
    @Assert(k.contains("resume"), true)
    @Assert(k.size < 400, true)
}

@Test
public func testEveryScopeHasAGoal(): Unit {
    // 每个 scope 都要有收尾条件，否则半自动任务书会缺一段（写漏了 AI 会自己发挥）
    for (s in ["port", "deps", "build", "hap", "sign", "deploy", "verify"]) {
        let g = autoPortScopeGoal(s)
        @Assert(g.size > 20, true)
        @Assert(g.contains("做完"), true)
    }
    // 未知 scope：空串（调用方据此退回全自动文案，不编一段假目标）
    @Assert(autoPortScopeGoal("nope"), "")
    @Assert(autoPortScopeGoal("all"), "")
}

@Test
public func testAutoPortStateClearHistoryKeepsPolls(): Unit {
    // agent 正在跑工具时清快照：窗口重开，但 polls 计数保留（进度显示要用）
    let st = AutoPortState()
    st.pushSig("a")
    st.pushSig("a")
    st.pushSig("a")
    @Assert(st.polls, 3)
    @Assert(isStalled(st.history, 3), true)
    st.clearHistory()
    @Assert(Int64(st.history.size), 0)
    @Assert(st.polls, 3)
    @Assert(isStalled(st.history, 3), false)
}

@Test
public func testStallWindowIsLongerThanOneLlmTurn(): Unit {
    // 轮询 900ms：阈值必须明显大于一次 LLM 思考（5-30s），否则正常停顿就误报。
    // 0.39.7 把阈值设成 6（≈5.4s），端到端实跑反复误报。
    @Assert(AUTOPORT_STALL_POLLS >= 15, true)
}

@Test
public func testBusyExemptHasUpperBound(): Unit {
    // 「正在跑工具」的豁免必须有上限：工具挂死后 busy 不能永久压住停滞判定
    // （2026-11-07 实测：引擎的 find / 把工具调用挂住 565s+，界面只剩"执行中"）
    @Assert(busyStillExempt(0, AUTOPORT_BUSY_MAX_SECS), true)
    @Assert(busyStillExempt(AUTOPORT_BUSY_MAX_SECS - 1, AUTOPORT_BUSY_MAX_SECS), true)
    @Assert(busyStillExempt(AUTOPORT_BUSY_MAX_SECS, AUTOPORT_BUSY_MAX_SECS), false)
    @Assert(busyStillExempt(565, AUTOPORT_BUSY_MAX_SECS), false)  // 挂死现场的实际读数
    // 上限 <= 0 = 不设限：显式关掉这道闸时不能反过来一直判停滞
    @Assert(busyStillExempt(99999, 0), true)
}

@Test
public func testNoteBusyMeasuresSecondsSinceToolStart(): Unit {
    let st = AutoPortState()
    // 首次见到 busy：只是记下起点
    @Assert(st.noteBusy(1000), 0)
    // 同一时刻再问：仍是 0，且起点不被刷新（否则永远算不出年龄）
    @Assert(st.noteBusy(1000), 0)
    // 5.6 秒后：向下取整到 5 秒
    @Assert(st.noteBusy(6600), 5)
    // 工具结束 → 计时清零，下一条工具重新起算
    st.clearBusy()
    @Assert(st.noteBusy(7000), 0)
    @Assert(st.noteBusy(9000), 2)
    // 新一轮迁移不该继承上一轮的计时
    st.reset("/p", "p", 120, 40)
    @Assert(st.noteBusy(12000), 0)
}

@Test
public func testDirectiveForbidsFullDiskSearch(): Unit {
    // 2026-11-07 事故：agent 为找 gen/ohos 跑 `find /` 全盘扫描，把工具调用挂死 565s+
    let inp = AutoPortInput()
    inp.project = "demo"
    inp.projectDir = "C:/work/demo"
    inp.scope = "all"
    let d = buildAutoPortDirective(inp)
    @Assert(d.contains("禁止全盘搜索"), true)
    @Assert(d.contains("find /"), true)
    // 必须同时给出"正确找法"，否则纪律只是一句禁令
    @Assert(d.contains("<工程>/gen/ohos"), true)
    @Assert(d.contains("<工程>/src-tauri/gen/ohos"), true)
    @Assert(d.contains("如实报告缺脚手架"), true)
}

@Test
public func testDirectiveTellsAgentHowToSignAndLogin(): Unit {
    // 2026-11-07 实测：任务书只写了 `sign --path .`，没写 CLI 早就有的 `--login` / `--auto`，
    // agent 于是自己开浏览器登录 AGC 网页（拿不到 tempToken、不注册设备），白花一次人工介入。
    let inp = AutoPortInput()
    inp.project = "demo"
    inp.projectDir = "C:/work/demo"
    inp.cliPath = "C:/lingqu/lingqu-cli.exe"
    inp.scope = "all"
    inp.device = true
    let d = buildAutoPortDirective(inp)
    // ① 两条真实存在的入口都要给到，且带可复制的绝对路径
    @Assert(d.contains("C:/lingqu/lingqu-cli.exe sign   --login"), true)
    @Assert(d.contains("C:/lingqu/lingqu-cli.exe sign   --auto --path ."), true)
    // ② 顺序写死：体检 → 登录 → 自动签发 → 重跑 hap
    @Assert(d.contains("## 签名与登录"), true)
    @Assert(d.contains("device-ids"), true)
    // ③ 明确「登录只能人做」，并且**禁止它自己开浏览器假扮**
    @Assert(d.contains("必须人在浏览器里授权一次"), true)
    @Assert(d.contains("不要自己 `start` / `rundll32` / `open`"), true)
    @Assert(d.contains("tempToken"), true)
    // ④ 要人介入时该说清的三件事（少一件人就得猜）
    @Assert(d.contains("为什么必须登录"), true)
    @Assert(d.contains("本机 UDID"), true)
    // ⑤ 报错对照：四种典型必须都在，别让 agent 拿 9568322 去瞎改代码
    @Assert(d.contains("9568320"), true)
    @Assert(d.contains("9568322"), true)
    @Assert(d.contains("00303074"), true)
    @Assert(d.contains("00303242"), true)
    // ⑥ 底线：不许伪造签名 / 改包名蹭别人 profile
    @Assert(d.contains("不许伪造签名"), true)
    @Assert(d.contains("不许改 `bundleName`"), true)
}

@Test
public func testSignScopeDirectiveAlsoCarriesLoginPath(): Unit {
    // 半自动「只做签名」这一步时同样要给出登录与自动签发，
    // 否则"点签名这一步"反而比全自动知道得更少（同一知识不能只在一条分支里）
    let inp = AutoPortInput()
    inp.project = "demo"
    inp.projectDir = "C:/work/demo"
    inp.scope = "sign"
    let d = buildAutoPortDirective(inp)
    @Assert(d.contains("sign --login"), true)
    @Assert(d.contains("sign --auto --path ."), true)
    @Assert(d.contains("不要自己开浏览器登录 AGC 网页"), true)
    // 半自动仍要"做完就停"
    @Assert(d.contains("做完停下"), true)
}

/*
 * 0.39.91：tauri v2 的 `frontendDist` 嵌在 `build` 段里。
 *
 * 现场 rust-music-3：`{"build":{"frontendDist":"ui"}}`，旧实现按**顶层键**取 ⇒ 空串
 * ⇒ distDir 回落成工程根的 `dist/`（该目录是空的）⇒ 指纹闸一路假红（§4-144）。
 */
@Test
public func testJsonStringPathOfNested(): Unit {
    let text = "{\"build\":{\"frontendDist\":\"ui\"}}"
    @Assert(jsonStringPathOf(text, "build.frontendDist"), "ui")
    // 顶层写法（v1／部分模板）也该认
    @Assert(jsonStringPathOf("{\"frontendDist\":\"../ui\"}", "frontendDist"), "../ui")
}

@Test
public func testJsonStringPathOfMissing(): Unit {
    @Assert(jsonStringPathOf("{\"build\":{}}", "build.frontendDist"), "")
    @Assert(jsonStringPathOf("[]", "build.frontendDist"), "")
    @Assert(jsonStringPathOf("not json at all", "build.frontendDist"), "")
}

/*
 * 0.39.129：R-1 监管态提醒——连撞 ≥2 步而 notes 还是空的，界面必须说出来
 * （0.39.120 实测缺口：EcoPaste 连撞 4 次坑，界面只写"步骤失败"）。
 */
func mkSkippedRow(step: String, why: String): MigrateRow {
    let r = mkAutoRow(step, true, false, "")
    r.skipped = why
    return r
}

/**
 * R-1「必转」闸（0.39.220）：撞坑却没落经验 ⇒ 收口结论必须被改写。
 *
 * 现场（2026-12-10 干净 HuLa）：228 行 trace 里 notes/diagnose/pr 真实调用 0 次，
 * 同一轮撞了四类坑，界面却报「已收尾／全部通过」。本用例钉住"一步失败就改结论"。
 */
@Test
public func testFlywheelClosureGateRewritesConclusion(): Unit {
    // notes 已落 → 不说话（agent 在用飞轮）
    let withNotes = ArrayList<MigrateRow>()
    withNotes.add(mkAutoRow("build", true, false, "compile error"))
    @Assert(flywheelClosureGateOf(withNotes, true, 0), "")
    // 没有失败步 → 不说话（空跑/全绿都不算未收口）
    let allOk = ArrayList<MigrateRow>()
    allOk.add(mkAutoRow("scan", true, true, ""))
    allOk.add(mkAutoRow("build", true, true, ""))
    @Assert(flywheelClosureGateOf(allOk, false, 0), "")
    // 一跳就够（与 hint 的 ≥2 不同）：1 步失败 + notes 空 → 必须点名"未收口"
    let one = ArrayList<MigrateRow>()
    one.add(mkAutoRow("build", true, false, "expected identifier"))
    let gate = flywheelClosureGateOf(one, false, 0)
    @Assert(gate.contains("未收口"), true)
    @Assert(gate.contains("notes"), true)
    @Assert(gate.contains("R-1"), true)
    // 跳过是环境事实（没设备/用户停了），不算撞坑
    let skippedOnly = ArrayList<MigrateRow>()
    skippedOnly.add(mkSkippedRow("deploy", "未连接真机"))
    @Assert(flywheelClosureGateOf(skippedOnly, false, 0), "")
    // B4（0.39.241）：步骤全 done 但 verify 有 fail、notes 仍空 ⇒ 也必须算未收口
    let allDone = ArrayList<MigrateRow>()
    allDone.add(mkAutoRow("scan", true, true, ""))
    allDone.add(mkAutoRow("verify", true, true, "可用率 75%"))
    let vgate = flywheelClosureGateOf(allDone, false, 1)
    @Assert(vgate.contains("未收口"), true)
    @Assert(vgate.contains("移植验收 1 项失败"), true)
    @Assert(vgate.contains("R-1"), true)
    // notes 已落 / verify 没 fail ⇒ 不说话
    @Assert(flywheelClosureGateOf(allDone, true, 1), "")
    @Assert(flywheelClosureGateOf(allDone, false, 0), "")
}

@Test
public func testFlywheelHintNeedsTwoFailuresAndEmptyNotes(): Unit {    // notes 已有内容 → agent 在用飞轮，不提醒（哪怕有失败）
    let withNotes = ArrayList<MigrateRow>()
    withNotes.add(mkAutoRow("build", true, false, "compile error"))
    withNotes.add(mkAutoRow("hap", true, false, "hvigor failed"))
    @Assert(flywheelHintOf(withNotes, true), "")
    // 只有 1 步失败 → 还不算"连撞"，不提醒
    let one = ArrayList<MigrateRow>()
    one.add(mkAutoRow("build", true, false, "compile error"))
    @Assert(flywheelHintOf(one, false), "")
    // 连撞 2 步 + notes 空 → 提醒，且点名落经验通道
    let two = ArrayList<MigrateRow>()
    two.add(mkAutoRow("build", true, false, "compile error"))
    two.add(mkAutoRow("hap", true, false, "hvigor failed"))
    let hint = flywheelHintOf(two, false)
    @Assert(hint.contains("notes"), true)
    @Assert(hint.contains("diagnose"), true)
    @Assert(hint.contains("R-1"), true)
    // 跳过是环境事实（没设备/用户停了），不算撞坑：跳 3 步也不提醒
    let skippedOnly = ArrayList<MigrateRow>()
    skippedOnly.add(mkSkippedRow("deploy", "未连接真机"))
    skippedOnly.add(mkSkippedRow("verify", "未连接真机"))
    skippedOnly.add(mkSkippedRow("report", "用户停了"))
    @Assert(flywheelHintOf(skippedOnly, false), "")
}
// ===== 0.39.153：无界面入口的提示词（必须纯 ASCII，§4-119）=====

@Test
public func headlessPromptIsAsciiAndPointsAtDirective(): Unit {
    let p = autoPortHeadlessPromptOf(".lingqu/autoport-directive.md")
    // cjh 的 `--mode json <prompt>` 把提示词当 argv；Windows 上非 ASCII 直接抛 Invalid unicode scalar value
    @Assert(hasNonAsciiOf(p), false)
    @Assert(p.contains(".lingqu/autoport-directive.md"), true)
    @Assert(p.contains("Do not ask for confirmation"), true)
    // 反例：工程路径含中文时，绝对路径就会带非 ASCII ⇒ 调用方应退回相对路径
    @Assert(hasNonAsciiOf("E:/工作/juCang/.lingqu/autoport-directive.md"), true)
}

// ===== 0.39.155：无界面轮的观测（进度解析 + 状态判定）=====

@Test
public func cjhProgressCountsToolsFromStderr(): Unit {
    // cjh --mode json 把进度写 stderr：`[cjh] tool start: bash`
    let err = "[cjh] json mode: running 0s\n[cjh] tool start: read_file\n[cjh] tool done: read_file 3ms\n" +
        "[cjh] tool start: bash\n[cjh] tool done: bash 169ms\n[cjh] tool start: skill_load\n"
    let (tools, last) = cjhProgressOf(err)
    @Assert(tools, 3)
    @Assert(last, "skill_load")
    // 没有进度行时给 0 与空串（别把"没输出"读成"跑了 1 次"）
    let (t0, l0) = cjhProgressOf("")
    @Assert(t0, 0)
    @Assert(l0, "")
}

@Test
public func cliRunVerdictDistinguishesRunningFromAborted(): Unit {
    // 终态直接说清
    @Assert(cliRunVerdictOf("done", 10, 40), "已完成")
    @Assert(cliRunVerdictOf("error", 10, 40).contains("失败"), true)
    // 还在预算内 ⇒ 跑着
    @Assert(cliRunVerdictOf("running", 60, 40), "跑着")
    // 超预算 + 2 分钟还没有终态 ⇒ 不能一直显示"跑着"（§4-136 第三态）
    @Assert(cliRunVerdictOf("running", 40 * 60 + 200, 40).contains("看起来已中断"), true)
    // 预算缺失时用默认值兜底，别把 limit 算成 2 分钟
    @Assert(cliRunVerdictOf("running", 600, 0), "跑着")
    // 认不出的 state 如实说"未知"，不许默默当成跑着
    @Assert(cliRunVerdictOf("weird", 10, 40).contains("未知"), true)
}

// ===== 0.39.188：起跑前只补 port（机械可重放、不抢 agent 的判断）=====

@Test
public func testPreRunOnlyForPortStep(): Unit {
    @Assert(preRunStepWantedOf("port"), true)
    @Assert(preRunStepWantedOf("build"), false)
    @Assert(preRunStepWantedOf("verify"), false)
    @Assert(preRunStepWantedOf(""), false)
}

// ===== 0.39.187：回合结论必须带八步进度（HuLa 那轮 3/8 却写「已完成」）=====

@Test
public func cliRunVerdictWithStepsTellsUnfinished(): Unit {
    // 回合正常退出、八步只跑了 3/8 ⇒ 绝不许说「已完成」
    let v = cliRunVerdictWithStepsOf("done", 866, 180, 3, 8, "交叉编译", "HAP 装配")
    @Assert(v.contains("3/8"), true)
    @Assert(v.contains("没迁完"), true)
    @Assert(v.contains("已完成"), false)
    @Assert(v.contains("交叉编译"), true)
    // 八步跑齐 ⇒ 才能说完成
    let ok = cliRunVerdictWithStepsOf("done", 866, 180, 8, 8, "", "")
    @Assert(ok.contains("已完成"), true)
    @Assert(ok.contains("8/8"), true)
    // 没读到断点板（total=0）⇒ 退回旧口径，不假装知道进度
    @Assert(cliRunVerdictWithStepsOf("done", 10, 40, 0, 0, "", ""), "已完成")
    // 回合异常 ⇒ 带进度且指向日志
    let err = cliRunVerdictWithStepsOf("error", 10, 40, 2, 8, "", "")
    @Assert(err.contains("异常结束"), true)
    @Assert(err.contains("2/8"), true)
    // 还在跑 ⇒ 仍是旧口径（跑着 / 看起来已中断）
    @Assert(cliRunVerdictWithStepsOf("running", 60, 40, 1, 8, "", ""), "跑着")
}

// ===== 0.39.157：设备离线默认不白烧一轮（除非显式 --allow-offline）=====

@Test
public func offlineRoundIsRefusedUnlessAllowed(): Unit {
    // 离线 + 没给开关 ⇒ 拦住，并说清怎么办（这是 juCang 83%→50% 那次的教训）
    let msg = autoPortOfflineGuardOf(false, false)
    @Assert(msg.contains("设备不在线"), true)
    @Assert(msg.contains("--allow-offline"), true)
    // 离线但显式允许 ⇒ 放行（只想让它改代码/看落档）
    @Assert(autoPortOfflineGuardOf(false, true), "")
    // 在线 ⇒ 永远放行，不给开关也不拦
    @Assert(autoPortOfflineGuardOf(true, false), "")
    @Assert(autoPortOfflineGuardOf(true, true), "")
}

/*
 * 「CLI 不在手上就不开跑」（0.39.170）。
 *
 * 现场（用户实测，新机器上的单文件包）：任务书里只有裸命令名 `lingqu-cli`，agent 撞
 * `exit code: 127 … lingqu-cli: command not found` 后原地摸索二十多轮，界面上还写着"在跑"。
 * 判据：cliPath 为空 ⇒ 必须给出可照做的三条修法；有路径 ⇒ 放行（不许拦正在干活的 agent）。
 */
@Test
public func testAutoportCliGuardOnlyBlocksWhenMissing(): Unit {
    // 有路径：放行（已在仓库里正常构建时不该被拦）
    @Expect(autoportCliErrorOf("E:\\work\\cli\\main.exe", ""), "")
    // 空 / 只有空白：拦，且文案里要有"找不到 lingqu-cli"与三条修法（用户照做就能修好）
    let e1 = autoportCliErrorOf("", "cli/target/release/bin/main.exe / lingqu-cli.exe")
    @Assert(e1.contains("找不到 lingqu-cli"))
    @Assert(e1.contains("cjpm build"))
    @Assert(e1.contains("LINGQU_CLI"))
    // 已查过的位置要带到文案里，否则用户不知道我们找过哪儿
    @Assert(e1.contains("cli/target/release/bin/main.exe"))
    // 空白串也算没有（与 resolveCliExe 的"空串 = 没找到"同口径）
    @Assert(autoportCliErrorOf("   ", "").contains("找不到 lingqu-cli"))
}

/*
 * 交给 agent 的路径必须是 bash 友好的（0.39.172）。
 *
 * 现场（用户新机器实测）：任务书里 CLI 入口写成 `C:\Users\GL2682\AppData\Local\lingqu\cjh\lingqu-cli.exe`，
 * agent 原样粘进 bash（未加引号）⇒ `\U`/`\A`/`\L` 被当转义吃掉，命令成了
 * `C:UsersGL2682AppDataLocallingqucjhlingqu-cli.exe`，报 `command not found`（exit code 127），
 * 它还把它当成"Windows 路径被 bash 解析错"去换写法重试，白烧轮次。
 */
@Test
public func testBashPathOfUsesForwardSlashes(): Unit {
    // Windows 反斜杠 → 正斜杠（CreateProcess 认正斜杠，bash 也不会吃它）
    @Expect(bashPathOf("C:\\Users\\a\\AppData\\Local\\lingqu\\cjh\\lingqu-cli.exe"),
        "C:/Users/a/AppData/Local/lingqu/cjh/lingqu-cli.exe")
    // 已是正斜杠 / POSIX 形态：原样返回
    @Expect(bashPathOf("C:/Users/a/lingqu-cli.exe"), "C:/Users/a/lingqu-cli.exe")
    @Expect(bashPathOf("/usr/local/bin/lingqu-cli"), "/usr/local/bin/lingqu-cli")
    // 空串不炸
    @Expect(bashPathOf(""), "")
    // 带空格的路径：归一后仍是完整一条（引号由调用方按需加）
    @Expect(bashPathOf("C:\\Program Files\\lingqu\\lingqu-cli.exe"),
        "C:/Program Files/lingqu/lingqu-cli.exe")
}

/*
 * 环境闸（0.39.174）：工具链没就绪就不许开跑。
 *
 * 现场（用户实测，新机器）：体检报了 6 项缺失（rustc / llvm-mingw / NDK / DevEco / hvigor / ohpm / hdc），
 * 点「一键迁移」照样把 agent 放出去，它一路撞 127 与编译失败，白烧整轮才停。
 * 判据两条：① 必需项缺 ⇒ 返回拦截说明（带"缺什么 / 去哪下"）；② 只拦这一步真正需要的项。
 */
func envAllOk(): Array<EnvCheck> {
    // 注意：**不含 llvm-mingw**（非 Windows 宿主就不该出现这一项）——顺带验证"表里没有的不算缺"
    return [
        EnvCheck("rustc", "Rust 工具链（rustc / cargo）", "交叉编译", "/x/rustc", "hint-rustc"),
        EnvCheck("ohos-ndk", "OHOS NDK（clang / sysroot）", "交叉编译", "/x/clang", "hint-ndk"),
        EnvCheck("deveco", "DevEco Studio", "HAP 装配", "/x/deveco", "hint-deveco"),
        EnvCheck("hvigor", "hvigor 构建器", "HAP 装配", "/x/hvigor", "hint-hvigor"),
        EnvCheck("ohpm", "ohpm 包管理器", "HAP 装配", "/x/ohpm", "hint-ohpm"),
        EnvCheck("hdc", "hdc 设备桥", "真机部署", "/x/hdc", "hint-hdc"),
        EnvCheck("cjh", "AI 引擎 cjh（内置）", "AI 面板", "/x/cjh", "hint-cjh"),
        EnvCheck("lingqu-cli", "lingqu-cli（AI 用的命令行）", "一键迁移 / AI 面板", "/x/cli", "hint-cli")
    ]
}

@Test
public func testAutoportRequiredEnvIdsByScope(): Unit {
    let all = autoportRequiredEnvIdsOf("all")
    // 全流程：交叉编译 + HAP 装配 + 真机 + 引擎 + CLI 都要
    @Assert(all.contains("rustc") && all.contains("ohos-ndk") && all.contains("deveco"))
    @Assert(all.contains("hvigor") && all.contains("ohpm") && all.contains("hdc"))
    @Assert(all.contains("cjh") && all.contains("lingqu-cli"))
    // 只改代码 / 只读落档：不该被 DevEco / NDK 缺席挡住
    let port = autoportRequiredEnvIdsOf("port")
    @Assert(port.size == 2 && port.contains("cjh") && port.contains("lingqu-cli"))
    // 交叉编译只需要工具链那一套
    let build = autoportRequiredEnvIdsOf("build")
    @Assert(build.contains("rustc") && build.contains("llvm-mingw") && build.contains("ohos-ndk"))
    @Assert(!build.contains("deveco"))
    // HAP 装配：DevEco 那一套，但不需要 rustc
    let hap = autoportRequiredEnvIdsOf("hap")
    @Assert(hap.contains("deveco") && hap.contains("hvigor") && hap.contains("ohpm"))
    @Assert(!hap.contains("rustc"))
    // 未知 scope 走最小集（别拿不相干的项阻塞）
    let unknown = autoportRequiredEnvIdsOf("whatever")
    @Assert(unknown.size == 2 && unknown.contains("lingqu-cli"))
}

@Test
public func testAutoportEnvGatePassesWhenReady(): Unit {
    let items = envAllOk()
    // 全齐 ⇒ 不拦；且 llvm-mingw 不在表里也不算缺（非 Windows 宿主就是这样）
    @Expect(autoportEnvBlockOf(items, "all"), "")
    @Assert(autoportEnvMissingIdsOf(items, "all").size == 0)
}

@Test
public func testAutoportEnvGateBlocksWithHint(): Unit {
    // rustc 与 NDK 缺失 ⇒ 拦截，且把"缺什么 + 去哪下"写进去
    let items = envAllOk()
    items[0] = EnvCheck("rustc", "Rust 工具链（rustc / cargo）", "交叉编译", "", "hint-rustc")
    items[1] = EnvCheck("ohos-ndk", "OHOS NDK（clang / sysroot）", "交叉编译", "", "hint-ndk")
    let missing = autoportEnvMissingIdsOf(items, "all")
    @Assert(missing.size == 2 && missing.contains("rustc") && missing.contains("ohos-ndk"))
    let block = autoportEnvBlockOf(items, "all")
    @Assert(block.size > 0)
    @Assert(block.contains("缺 2 项"))
    @Assert(block.contains("Rust 工具链"))
    @Assert(block.contains("hint-rustc"))
    // 同一次缺失，在"只改代码"的 scope 下**不该**被拦（rustc 不是那一步的必需项）
    @Expect(autoportEnvBlockOf(items, "port"), "")
}

/*
 * 从体检提示里取下载链接（0.39.174）——界面要给「打开下载页」按钮，取不到链接就只剩文字。
 * 用户实测原话：「给出明确的提醒和链接，提示用户先安装环境」。
 */
@Test
public func testFirstUrlOfExtractsLink(): Unit {
    // 取第一个链接，遇中文标点截断（URL 是纯 ASCII，按字节切不会破坏 UTF-8）
    @Expect(firstUrlOf("装 rustup（https://rustup.rs/ ，一路回车）→ 组件勾 gnu"),
        "https://rustup.rs/")
    @Expect(firstUrlOf("去哪下：https://github.com/mstorsjo/llvm-mingw/releases （选 zip）"),
        "https://github.com/mstorsjo/llvm-mingw/releases")
    // http 也认
    @Expect(firstUrlOf("看 http://example.com/doc 这页"), "http://example.com/doc")
    // 尾随的 ASCII 标点要剥掉（否则链接打不开）
    @Expect(firstUrlOf("见 https://example.com/a)."), "https://example.com/a")
    // 没有链接 / 空串
    @Expect(firstUrlOf("它随 DevEco 一起装"), "")
    @Expect(firstUrlOf(""), "")
}

/*
 * 缺项明细要带**可点的下载链接**（0.39.174）。
 * 用户原话：「给出明确的提醒和链接，提示用户先安装环境」——所以拦截回包里必须带 url，
 * 界面才能渲染「打开下载页」按钮；只给文字等于没给到。
 */
@Test
public func testAutoportEnvMissingDetailCarriesUrl(): Unit {
    let items = envAllOk()
    items[0] = EnvCheck("rustc", "Rust 工具链（rustc / cargo）", "交叉编译", "",
        "装 rustup（https://rustup.rs/ ，Windows 下 rustup-init.exe 一路回车）")
    let detail = autoportEnvMissingDetailOf(items, "build")
    @Assert(detail.contains("\"id\": \"rustc\"") || detail.contains("\"id\":\"rustc\""))
    @Assert(detail.contains("https://rustup.rs/"))
    // 只要必需项：build 不需要 deveco，所以明细里不该出现它
    @Assert(!detail.contains("hint-deveco"))
}

/*
 * 签名纪律：只走 sign --auto（0.39.179）。
 *
 * 现场（HuLa 真机跑一键迁移）：`sign --auto` 因 token 失效失败，任务书那句「重跑 sign --login」
 * agent 看到了却没执行（轨迹里只有它复述这句话），界面也没入口 ⇒ 它在签名上反复绕圈烧轮次。
 * 用户原话：「应该优先让其自动签名啊，别来回去找其他的签名在那反复烧轮次」。
 * 判据：任务书必须写死「签名只走 sign --auto」，并说明 **token 失效时它自己起登录**、
 * 人只需授权后重跑同一条；同时明令不许去 DevEco 手工签名/换别的方案。
 */
@Test
public func testDirectivePinsSigningToAutoOnly(): Unit {
    let inp = AutoPortInput()
    inp.project = "hula-clean"
    inp.projectDir = "E:/test/hula-clean"
    inp.cliPath = "C:/lingqu/lingqu-cli.exe"
    inp.device = true
    let d = buildAutoPortDirective(inp)
    @Assert(d.contains("sign --auto"), true)
    // ① 自己起登录（不再要 agent 单独跑 --login）
    @Assert(d.contains("自己起登录"), true)
    // ② 只这一条路
    @Assert(d.contains("签名只走"), true)
    // ③ 反例写死：别去 DevEco 手工签名
    @Assert(d.contains("不许去 DevEco 手工点签名"), true)
}

/**
 * B1（0.39.241）：断点板 100% 只是「8 步均有结论」，不等于移植成功——
 * verdict 只在移植验收全过时才写「全部通过」，否则带通过率与 fail/未测。
 */
@Test
public func testVerifyBriefAndVerdictNotAllPass(): Unit {
    // 没跑过 verify（total<=0）⇒ 空串，不编数字
    @Assert(verifyBriefOf(0, 0, 0, 0), "")
    let b = verifyBriefOf(3, 1, 3, 7)
    @Assert(b.contains("3/7"), true)
    @Assert(b.contains("失败 1"), true)
    @Assert(b.contains("未测 3"), true)
    let rows = ArrayList<MigrateRow>()
    rows.add(mkAutoRow("scan", true, true, ""))
    rows.add(mkAutoRow("verify", true, true, ""))
    let bad = autoportVerdictWithVerify(rows, true, false, 3, 1, 3, 7)
    @Assert(bad.contains("全部通过"), false)
    @Assert(bad.contains("均有结论"), true)
    @Assert(bad.contains("3/7"), true)
    let good = autoportVerdictWithVerify(rows, true, false, 7, 0, 0, 7)
    @Assert(good.contains("全部通过"), true)
    // 没跑 verify 时不叫「全部通过」
    let noVerify = autoportVerdictWithVerify(rows, true, false, 0, 0, 0, 0)
    @Assert(noVerify.contains("全部通过"), false)
    @Assert(noVerify.contains("均有结论"), true)
    @Assert(verifyAllPassedOf(7, 0, 0, 7), true)
    @Assert(verifyAllPassedOf(3, 1, 3, 7), false)
    @Assert(verifyAllPassedOf(0, 0, 0, 0), false)
}
