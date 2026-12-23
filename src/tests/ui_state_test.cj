package lingqu.tests

import lingqu.*
import std.fs.*

/*
 * 启动带回上次工程：**落档即真值**（0.39.44）。
 *
 * 起因（用户要求「启动时自动带回上次工程」）：先在界面上用 `localStorage` 记工程，
 * 结果两次冷启动都还是「未选工程」。查下去才发现本应用页面跑在 WebView2 里，
 * `localStorage.setItem` 直接抛 `SecurityError`（`LINGQU_UI_PROBE=store` 自检证据：
 * `storeProbe = before||SecurityError|tauri://localhost`）。
 *
 * 所以真值只能来自落档：上一次 `t2h:ui_report` 写的 `.lingqu/ui-report.json` 里就有
 * `currentProject`。这里把"从这份 JSON 文本里取上次工程"钉成纯函数单测——
 * 取不到/坏档都不能抛异常（否则启动即崩，比带不回工程严重得多）。
 */

@Test
public func testLastProjectOfNormal(): Unit {
    let text = "{\"currentProject\":\"C:/Users/yang/Desktop/test/m3u8dl-tauri\",\"width\":1264}"
    @Expect(lastProjectOf(text), "C:/Users/yang/Desktop/test/m3u8dl-tauri")
}

@Test
public func testLastProjectOfBackslashPath(): Unit {
    let text = "{\"currentProject\":\"E:\\\\test\\\\rust\\\\m3u8dl-tauri\"}"
    @Expect(lastProjectOf(text), "E:\\test\\rust\\m3u8dl-tauri")
}

@Test
public func testLastProjectOfMissingKey(): Unit {
    // 没有这个键 → 空串（不能返回别的字段充数）
    @Expect(lastProjectOf("{\"width\":1264}"), "")
    // 类型不对也是空串
    @Expect(lastProjectOf("{\"currentProject\":123}"), "")
}

@Test
public func testLastProjectOfBrokenInput(): Unit {
    // 空文本 / 坏 JSON / 只有空白：一律空串，绝不抛异常
    @Expect(lastProjectOf(""), "")
    @Expect(lastProjectOf("   "), "")
    @Expect(lastProjectOf("{\"currentProject\":"), "")
    @Expect(lastProjectOf("null"), "")
}

@Test
public func testLastProjectOfEmptyValue(): Unit {
    // 上次报告时其实也没选工程（currentProject 是空串）→ 仍然空串，别把它当路径
    @Expect(lastProjectOf("{\"currentProject\":\"\"}"), "")
}

@Test
public func testShouldRestoreLastProjectChecksExistence(): Unit {
    // 0.39.48：带回之前必须判"它还在不在"——
    // 用户实测场景就是"上次的工程目录已被删"，带回来等于把「路径不存在」甩给用户
    @Expect(shouldRestoreLastProject("C:/work/demo", true), true)
    @Expect(shouldRestoreLastProject("C:/work/demo", false), false)
    // 空 / 只有空白：不带回（别把空串当工程）
    @Expect(shouldRestoreLastProject("", true), false)
    @Expect(shouldRestoreLastProject("   ", true), false)
    // 反例：磁盘上没有就一律不带（哪怕路径写得再正确）
    @Expect(shouldRestoreLastProject("E:\\deleted\\proj", false), false)
}

/*
 * 恢复裁决升成三态（0.39.170）。
 *
 * 现场（0.39.169 记录）：连续 4 轮启动都恢复到**已被删除**的 `note-gen-2`，而
 * `shouldRestoreLastProject(不存在)` 本应拦住。根因收窄到"Bool 判据装不下两种事实"：
 * 「压根没记录」与「记录指向一个已删除目录」在 Bool 里都是 false，界面只能拿
 * `=== false` 去猜，一旦后端漏给这个键就被当成"可以恢复"（§4-160：判据不许有默认真值）。
 */
@Test
public func testLastProjectVerdictThreeStates(): Unit {
    // 没记录（含只有空白）→ empty：界面据此允许退回未校验的线索
    @Expect(lastProjectVerdictOf("", true), "empty")
    @Expect(lastProjectVerdictOf("   ", true), "empty")
    // 记录在、目录已不在 → missing：界面一律清掉，并把这条路径写进 projRestoreSkipped
    @Expect(lastProjectVerdictOf("E:\\gone\\proj", false), "missing")
    @Expect(lastProjectVerdictOf("E:\\gone\\proj", true), "ok")
    @Expect(lastProjectVerdictOf("E:\\work\\proj", true), "ok")
    // 老 Bool 判据必须与新三态同源：只有 ok 才允许带回来
    @Assert(shouldRestoreLastProject("E:\\work\\proj", true))
    @Assert(!shouldRestoreLastProject("E:\\gone\\proj", false))
    @Assert(!shouldRestoreLastProject("   ", true))
}

/*
 * CLI 候选的绝对/相对判定（0.39.170）。
 *
 * 起因：单文件包以前不带 lingqu-cli，任务书只能退化到裸命令名，agent 撞
 * `exit code: 127 … lingqu-cli: command not found` 后白烧一轮。修法是让候选里同时有
 * 「相对当前目录的开发态产物」与「随包释放目录的绝对路径」——两者必须分开处理，
 * 否则 `cwd + sep + "D:/..."` 会拼出一个不存在的路径（这正是 0.37.0 断过的那一族）。
 */
@Test
public func testCliCandidateAbsolute(): Unit {
    @Expect(cliCandidateIsAbsolute("D:/work/lingqu-cli.exe"), true)
    @Expect(cliCandidateIsAbsolute("D:\\work\\lingqu-cli.exe"), true)
    @Expect(cliCandidateIsAbsolute("/usr/local/bin/lingqu-cli"), true)
    @Expect(cliCandidateIsAbsolute("\\\\server\\share\\lingqu-cli.exe"), true)
    // 相对：开发态产物与发布态同目录那份，都按 CWD 展开
    @Expect(cliCandidateIsAbsolute("cli/target/release/bin/main.exe"), false)
    @Expect(cliCandidateIsAbsolute("lingqu-cli.exe"), false)
    @Expect(cliCandidateIsAbsolute(""), false)
    // 单字符不许越界（取第二个字符前要判长度）
    @Expect(cliCandidateIsAbsolute("D"), false)
}

/*
 * 随包 CLI 只认"对得上指纹"的那份（0.39.170，§2.3 同一条纪律）。
 *
 * 普通构建里 `PACKED_CLI_SHA256` 是空串（没内嵌 CLI），此时**任何路径都不许**被当成
 * "随包那份"——否则会绕过校验去执行一个来路不明的同名文件。
 */
@Test
public func testPackedCliUsableRefusesUnverified(): Unit {
    @Assert(!packedCliUsable(""))
    @Assert(!packedCliUsable("cli/target/release/bin/main.exe"))
    @Assert(!packedCliUsable("C:\\no\\such\\lingqu-cli.exe"))
}

/*
 * 自检日志滚动判据（0.39.171，§4-239）。
 *
 * 现场：`.lingqu/ui-report.log` 自 2026-11-19 起停在 83,515,400 B 不再增长 —— 落盘是
 * 「读全文 → 拼一行 → 覆写」，文件一大就写失败，异常又被 catch 吞掉 ⇒ 探针中间序列全丢。
 * 改成追加写之后必须**有上限**，否则迟早又涨到几十 MB；这就是那个上限判据。
 */
@Test
public func testUiReportLogRotateDue(): Unit {
    let limit: Int64 = 8 * 1024 * 1024
    // 没到阈值：继续追加（滚动会丢历史，能不动就不动）
    @Assert(!uiReportLogRotateDueOf(0, limit))
    @Assert(!uiReportLogRotateDueOf(limit - 1, limit))
    // 到阈值 / 超过：滚成 .1，从空文件重新追加
    @Assert(uiReportLogRotateDueOf(limit, limit))
    @Assert(uiReportLogRotateDueOf(limit * 10, limit))
    // limit <= 0 = 关掉滚动（测试与"想保留全量"的场景）
    @Assert(!uiReportLogRotateDueOf(limit * 10, 0))
    @Assert(!uiReportLogRotateDueOf(limit * 10, -1))
}

/*
 * 真机连接状态刷新回归（用户实测 2026-12-23）：
 * 现场：USB 真机在线（`hdc list targets` 有设备，CLI `t2h:env` 回 deviceCount=1），
 * 但界面「① 项目/环境」显示「没检测到鸿蒙真机」。根因：`loadEnv()` 只在启动与点「重新体检」时调用，
 * 切屏到 env 不重新体检，界面一直显示启动时的旧快照（`envDeviceCount=0`）。
 * 判据：进屏必须重新 loadEnv；顶栏要有真机胶囊（已连接/未连接）；ui_report 字段两处同源。
 */
@Test
public func testEnvScreenReProbesDeviceAndTopbarShowsIt(): Unit {
    let html = String.fromUtf8(File.readFrom("assets/ui/index.html"))
    let mainSrc = String.fromUtf8(File.readFrom("src/main.cj"))
    // 顶栏真机胶囊存在，且有两态文案
    @Assert(html.contains("id=\"chipDev\""), true)
    @Assert(html.contains("真机已连接"), true)
    @Assert(html.contains("真机未连接"), true)
    // 顶栏精简（用户实测 2026-12-23）：版本/环境/真机/引擎状态统一收进左下角 .rail-f，
    // 顶栏不再有状态胶囊与版本徽标（否则 48px 一行又挤又重复）
    @Assert(html.contains("<div class=\"chip\""), false)
    @Assert(html.contains("id=\"appVer\""), false)
    @Assert(html.contains("class=\"rail-f\""), true)
    @Assert(html.contains("id=\"txtEnv\""), true)
    // 进入 ① 项目/环境 必须重新体检（不能只刷最近项目）
    @Assert(html.contains("if (name === 'env') {"), true)
    @Assert(html.contains("try { loadEnv(); }"), true)
    // LINGQU_UI_PROBE=envdevice 自检入口
    @Assert(html.contains("mode === 'envdevice'"), true)
    // 白名单两处同源（§4-60）
    @Assert(html.contains("envDeviceChip:"), true)
    @Assert(mainSrc.contains("o.put(\"envDeviceChip\""), true)
    @Assert(html.contains("envLoads:"), true)
    @Assert(mainSrc.contains("o.put(\"envLoads\""), true)
    @Assert(html.contains("topbarChips:"), true)
    @Assert(mainSrc.contains("o.put(\"topbarChips\""), true)
    @Assert(html.contains("topbarVersion:"), true)
    @Assert(mainSrc.contains("o.put(\"topbarVersion\""), true)
    @Assert(html.contains("railStatusRows:"), true)
    @Assert(mainSrc.contains("o.put(\"railStatusRows\""), true)
    @Assert(html.contains("railEnvText:"), true)
    @Assert(mainSrc.contains("o.put(\"railEnvText\""), true)
}
