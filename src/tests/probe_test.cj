package lingqu.tests

import std.collection.*
import stdx.encoding.json.*
import lingqu.*

/*
 * 真机功能探针（`lingqu-cli probe`）的单测（纯函数，D-009）。
 *
 * 这里钉的是**判据**，不是文案：
 *   · 点完"只有时钟在变"必须判 fail——版面节点数 35→34 这种差值造不出通过；
 *   · 点完真的冒出新东西（新节点文本 / 日志出现期望行）才算 pass；
 *   · dump 失败（点前版面是空的）只能判 unknown，绝不能当通过；
 *   · 写回落档是**合并**，不许把别的功能项的结论冲掉（`verify_feed` 按 features 逐项读）。
 */

/** 一个节点（测试里手工造版面树用） */
func nodeOf(text: String, bounds: String, clickable: Bool): LayoutNode {
    let n = LayoutNode()
    n.text = text
    match (parseBoundsOf(bounds)) {
        case Some(b) =>
            n.left = b[0]
            n.top = b[1]
            n.right = b[2]
            n.bottom = b[3]
            n.valid = true
        case None => ()
    }
    n.clickable = clickable
    return n
}

@Test
public func testParseBoundsCentre(): Unit {
    // 设备实际格式（1840×2800 视口）："[840,0][1000,80]"
    let b = match (parseBoundsOf("[840,0][1000,80]")) {
        case Some(v) => v
        case None => return
    }
    @Assert(b[0], 840)
    @Assert(b[1], 0)
    @Assert(b[2], 1000)
    @Assert(b[3], 80)
    let c = clickCentreOf(b[0], b[1], b[2], b[3])
    @Assert(c[0], 920)
    @Assert(c[1], 40)
    // 非法输入必须是 None，不许默默当成 0 坐标（点错地方比报错更糟）
    var bad = 0
    match (parseBoundsOf("")) {
        case Some(_) => bad += 1
        case None => ()
    }
    match (parseBoundsOf("[1,2][3]")) {
        case Some(_) => bad += 1
        case None => ()
    }
    match (parseBoundsOf("oops")) {
        case Some(_) => bad += 1
        case None => ()
    }
    @Assert(bad, 0)
}

@Test
public func testParseLayoutNodesNested(): Unit {
    // uitest dumpLayout 的真实形态：{attributes, children:[...]}，深两层
    let json = "{\"attributes\":{\"bounds\":\"[0,0][1840,2800]\",\"text\":\"\"},\"children\":[" +
        "{\"attributes\":{\"bounds\":\"[100,200][400,300]\",\"text\":\"开始下载\",\"clickable\":\"true\"},\"children\":[]}," +
        "{\"attributes\":{\"bounds\":\"[100,400][400,500]\",\"text\":\"选择文件\",\"clickable\":\"false\"}," +
        "\"children\":[{\"attributes\":{\"bounds\":\"[120,420][380,480]\",\"text\":\"选择文件\",\"clickable\":\"true\"},\"children\":[]}]}]}"
    let nodes = parseLayoutNodes(json)
    // 三条有文本的节点都要收到（根节点 text 空，不算）
    @Assert(nodes.size, 3)
    var foundStart = false
    for (n in nodes) {
        if (n.text == "开始下载") {
            foundStart = true
            @Assert(n.clickable, true)
            @Assert(n.left, 100)
            @Assert(n.right, 400)
        }
    }
    @Assert(foundStart, true)
}

@Test
public func testFindNodeByTextPrefersInner(): Unit {
    let nodes = ArrayList<LayoutNode>()
    nodes.add(nodeOf("选择文件", "[100,400][400,500]", false))
    nodes.add(nodeOf("选择文件", "[120,420][380,480]", true))
    nodes.add(nodeOf("开始下载", "[100,200][400,300]", true))
    let hit = match (findNodeByText(nodes, "选择文件")) {
        case Some(n) => n
        case None => return
    }
    // 取最小面积的那个（内层真正接收点击的节点），不是第一个命中的外框
    @Assert(hit.left, 120)
    @Assert(hit.right, 380)
}

@Test
public func testFindNodeByTextNotFound(): Unit {
    let nodes = ArrayList<LayoutNode>()
    nodes.add(nodeOf("开始下载", "[100,200][400,300]", true))
    var hits = 0
    match (findNodeByText(nodes, "选择文件")) {
        case Some(_) => hits += 1
        case None => ()
    }
    @Assert(hits, 0)
}

@Test
public func testTimeTextDetection(): Unit {
    @Assert(looksLikeTimeText("15:35:24"), true)
    @Assert(looksLikeTimeText("15:35"), true)
    @Assert(looksLikeTimeText("9:05"), true)
    @Assert(looksLikeTimeText("选择文件"), false)
    @Assert(looksLikeTimeText(""), false)
    @Assert(looksLikeTimeText("0 件商品"), false)
}

@Test
public func testProbeUnknownWhenOnlyClockChanges(): Unit {
    // 现场真值（m3u8dl-tauri 点「选择文件」）：节点 35→34，只有时钟文本变了
    // 口径（0.39.102）：**unknown 不是 fail**——工具分不清"没点中"与"真无响应"，
    // 判 fail 会让可用率凭观测缺陷下降（与假 pass 对称的谎报）。
    let before = ArrayList<LayoutNode>()
    before.add(nodeOf("15:35:01", "[900,10][1000,60]", false))
    before.add(nodeOf("开始下载", "[100,200][400,300]", true))
    let after = ArrayList<LayoutNode>()
    after.add(nodeOf("15:35:24", "[900,10][1000,60]", false))
    after.add(nodeOf("开始下载", "[100,200][400,300]", true))
    let v = judgeProbe(before, after, "", "")
    @Assert(v.verdict, "unknown")
    // note 必须说清"点了没反应、不据此判不可用"，不能让读的人以为测过了
    @Assert(v.note.contains("新增"), false)
    @Assert(v.note.contains("没点中"), true)
}

@Test
public func testProbeIgnoresPunctuationAndDigitsAsChange(): Unit {
    // 实测 note-gen-2：点「保存到」冒出「09、:、48」、点「添加」冒出「, ? !」都被判过 pass
    // ——纯数字/半角标点的版面变化不算"点了有反应"
    let before = ArrayList<LayoutNode>()
    before.add(nodeOf("保存到", "[100,200][400,300]", true))
    let after = ArrayList<LayoutNode>()
    after.add(nodeOf("保存到", "[100,200][400,300]", true))
    after.add(nodeOf("," , "[0,0][10,10]", false))
    after.add(nodeOf("?", "[0,0][10,10]", false))
    after.add(nodeOf("! " , "[0,0][10,10]", false))
    after.add(nodeOf("48", "[900,10][1000,60]", false))
    let v = judgeProbe(before, after, "", "")
    @Assert(v.verdict, "unknown")
    // 换成真正的新文本，就该判 pass
    let after2 = ArrayList<LayoutNode>()
    after2.add(nodeOf("保存到", "[100,200][400,300]", true))
    after2.add(nodeOf("选择文件夹", "[0,0][10,10]", false))
    @Assert(judgeProbe(before, after2, "", "").verdict, "pass")
}

@Test
public func testProbePassesOnNewNode(): Unit {
    // 点了之后真弹出选择器：多出一批新文本
    let before = ArrayList<LayoutNode>()
    before.add(nodeOf("开始下载", "[100,200][400,300]", true))
    let after = ArrayList<LayoutNode>()
    after.add(nodeOf("开始下载", "[100,200][400,300]", true))
    after.add(nodeOf("最近使用", "[80,900][1760,960]", false))
    let v = judgeProbe(before, after, "", "")
    @Assert(v.verdict, "pass")
    @Assert(v.note.contains("最近使用"), true)
}

@Test
public func testProbePassesOnExpectedLog(): Unit {
    // 版面没变，但运行日志出现期望行（例：「请先输入 m3u8 地址」）→ 通道是通的
    let before = ArrayList<LayoutNode>()
    before.add(nodeOf("开始下载", "[100,200][400,300]", true))
    let after = ArrayList<LayoutNode>()
    after.add(nodeOf("开始下载", "[100,200][400,300]", true))
    let v = judgeProbe(before, after, "请先输入 m3u8 地址", "15:35:24 请先输入 m3u8 地址或选择本地文件")
    @Assert(v.verdict, "pass")
}

@Test
public func testEventProbeRequiresExpectedLogNotLayoutChange(): Unit {
    // 0.39.236：--event 模式下点“授权中心”会正常跳页（版面多出 37 条文本），
    // 但事件没回投时旧逻辑会凭版面变化写 event pass —— 事件模式必须只认日志行
    let before = ArrayList<LayoutNode>()
    before.add(nodeOf("授权中心", "[20,2469][480,2540]", true))
    let after = ArrayList<LayoutNode>()
    after.add(nodeOf("授权中心", "[20,2469][480,2540]", true))
    after.add(nodeOf("账号与订阅", "[640,118][800,184]", false))
    let missed = judgeEventProbe(before, after, "[lingqu-event] official-account-cards-updated",
        "12-17 20:33:00 I ARKWEB-CONSOLE: 页面加载完成\n")
    @Assert(missed.verdict, "unknown")
    @Assert(missed.note.contains("没出现期望行"), true)
    let hit = judgeEventProbe(before, after, "[lingqu-event] session-index-status",
        "12-17 20:21:14 I ARKWEB-CONSOLE: [lingqu-event] session-index-status true 0 0\n")
    @Assert(hit.verdict, "pass")
    // 探针没 dump 到版面也绝不能算通过
    let empty = ArrayList<LayoutNode>()
    @Assert(judgeEventProbe(empty, after, "some-log", "").verdict, "unknown")
}

@Test
public func testProbeUnknownWhenDumpFailed(): Unit {
    // 点前就没 dump 到（设备没连 / uitest 起不来）：只能 unknown，绝不是 pass
    let before = ArrayList<LayoutNode>()
    let after = ArrayList<LayoutNode>()
    after.add(nodeOf("开始下载", "[100,200][400,300]", true))
    let v = judgeProbe(before, after, "", "")
    @Assert(v.verdict, "unknown")
}

@Test
public func testMergeProbeKeepsOtherFeatures(): Unit {
    // 已有别的功能的结论，这次只补一个新功能——老条目一个字都不能丢
    let existing = "{\"_schema\":\"lingqu/verify-probe/v1\",\"serial\":\"OLD\",\"features\":{" +
        "\"start_download\":{\"verdict\":\"pass\",\"note\":\"老结论\",\"evidence\":\"a.json\"}}}"
    let merged = mergeProbeDocument(existing, "pick_m3u8_file", "fail", "点「选择文件」无弹出",
        ".lingqu/shots/pick.layout.json", "5VFUN26310G06052", "2026-11-08T16:00:00+08:00")
    let root = JsonValue.fromStr(merged).asObject()
    let feats = jsonFieldAsObject(root, "features")
    // 老条目还在
    let old = jsonFieldAsObject(feats, "start_download")
    @Assert(jsonFieldAsString(old, "verdict"), "pass")
    @Assert(jsonFieldAsString(old, "note"), "老结论")
    // 新条目按 verify_feed 认的字段名写（verdict / note / evidence）
    let nw = jsonFieldAsObject(feats, "pick_m3u8_file")
    @Assert(jsonFieldAsString(nw, "verdict"), "fail")
    @Assert(jsonFieldAsString(nw, "note"), "点「选择文件」无弹出")
    @Assert(jsonFieldAsString(nw, "evidence"), ".lingqu/shots/pick.layout.json")
    // 顶层 schema 与 serial 跟着刷新
    @Assert(jsonFieldAsString(root, "_schema"), "lingqu/verify-probe/v1")
    @Assert(jsonFieldAsString(root, "serial"), "5VFUN26310G06052")
}

@Test
public func testMergeProbeIntoEmptyDocument(): Unit {
    // 落档不存在（第一次跑）：从空串起也要能写出合法 JSON
    let merged = mergeProbeDocument("", "detect_ffmpeg", "pass", "未找到（回退二进制合并）", "", "S1",
        "2026-11-08T16:00:00+08:00")
    let root = JsonValue.fromStr(merged).asObject()
    @Assert(jsonFieldAsString(root, "_schema"), "lingqu/verify-probe/v1")
    let feats = jsonFieldAsObject(root, "features")
    let it = jsonFieldAsObject(feats, "detect_ffmpeg")
    @Assert(jsonFieldAsString(it, "verdict"), "pass")
}

// ------------------------------------------------------------------
// 事件通道（0.39.215）：`--event` 把结论写进 `event:<名称>`，
// 这是 `verify` 的「后端事件回投可用」唯一认的键（verify_feed.cj）。
// ------------------------------------------------------------------

@Test
public func testProbeEntryKeyUsesEventPrefix(): Unit {
    // 给了 --event：必须带 `event:` 前缀，否则 verify 读不到（该判据永远 unknown）
    @Assert(probeEntryKeyOf("", "download_done"), "event:download_done")
    // 同时给了功能名也以事件为准（事件通道更明确）
    @Assert(probeEntryKeyOf("start_download", "download_done"), "event:download_done")
    // 只给功能名：维持原口径（业务功能冒烟）
    @Assert(probeEntryKeyOf("start_download", ""), "start_download")
    // 两端空白要吃掉：argv 里多一个空格不该变成另一个键
    @Assert(probeEntryKeyOf(" start_download ", "  download_done  "), "event:download_done")
}

@Test
public func testProbeEventArgsRequireLogEvidence(): Unit {
    // 两个都没给：拒跑
    @Assert(probeEventArgsErrorOf("", "", "开始下载", "").size > 0, true)
    // 没给点击文本：拒跑
    @Assert(probeEventArgsErrorOf("", "evt", "", "x").size > 0, true)
    // --event 缺 --expect-log：拒跑（只按了按钮证明不了事件回来了）
    let e1 = probeEventArgsErrorOf("", "download_done", "开始下载", "")
    @Assert(e1.size > 0, true)
    @Assert(e1.contains("expect-log"), true)
    // 带日志证据：通过
    @Assert(probeEventArgsErrorOf("", "download_done", "开始下载", "event:download_done"), "")
    // 功能冒烟模式（无 --event）不要求 expect-log，保持原行为
    @Assert(probeEventArgsErrorOf("start_download", "", "开始下载", ""), "")
}

// ------------------------------------------------------------------
// 非点击触发通道（0.39.237）：点不出来的事件（deep link / 启动窗口显隐 / 外部动作）
// 用设备命令触发（launch / restart / deeplink / shell / observe），
// 证据仍只认运行日志行——非点击触发一律不看版面变化。
// ------------------------------------------------------------------

@Test
public func testProbeTriggerKindNormalization(): Unit {
    // 空 = 原路径（点击）
    @Assert(probeTriggerKindOf(""), "click")
    @Assert(probeTriggerKindOf("  CLICK "), "click")
    @Assert(probeTriggerKindOf("Deeplink"), "deeplink")
    @Assert(probeTriggerKindOf(" restart "), "restart")
    @Assert(probeTriggerKindOf("shell"), "shell")
    @Assert(probeTriggerKindOf("observe"), "observe")
    // 不认识的值不能默默当 click：返回空串让校验层拒跑
    @Assert(probeTriggerKindOf("clickk"), "")
}

@Test
public func testProbeTriggerArgsValidation(): Unit {
    // 不认识的触发方式：报错并点名 --trigger
    let bad = probeTriggerArgsErrorOf("", "", "evt", "", "", "", "log")
    @Assert(bad.contains("--trigger"), true)
    // click：仍要点击文本
    @Assert(probeTriggerArgsErrorOf("click", "", "evt", "", "", "", "log").contains("--click"), true)
    // launch / restart / observe：不需要点击文本，但必须给日志证据
    @Assert(probeTriggerArgsErrorOf("restart", "", "evt", "", "", "", "log"), "")
    let noLog = probeTriggerArgsErrorOf("restart", "", "evt", "", "", "", "")
    @Assert(noLog.size > 0, true)
    @Assert(noLog.contains("expect-log"), true)
    // 功能冒烟（无 --event）走非点击触发同样要日志（不认版面变化）
    @Assert(probeTriggerArgsErrorOf("launch", "startup", "", "", "", "", "").size > 0, true)
    @Assert(probeTriggerArgsErrorOf("observe", "", "evt", "", "", "", "log"), "")
    // deeplink：要 URI，且 URI 不能含空白/单引号（会被设备 shell 拆开）
    @Assert(probeTriggerArgsErrorOf("deeplink", "", "evt", "", "", "", "log").contains("--uri"), true)
    @Assert(probeTriggerArgsErrorOf("deeplink", "", "evt", "", "myapp://import?a=1", "", "log"), "")
    @Assert(probeTriggerArgsErrorOf("deeplink", "", "evt", "", "myapp://a b", "", "log").size > 0, true)
    @Assert(probeTriggerArgsErrorOf("deeplink", "", "evt", "", "myapp://a'x", "", "log").size > 0, true)
    // shell：要命令
    @Assert(probeTriggerArgsErrorOf("shell", "", "evt", "", "", "", "log").contains("--cmd"), true)
    @Assert(probeTriggerArgsErrorOf("shell", "", "evt", "", "", "aa force-stop com.x", "log"), "")
}

@Test
public func testProbeTriggerCommandSteps(): Unit {
    // launch / restart / deeplink：aa start -a <ability> -b <bundle>（deeplink 多一个带引号的 -U）
    let launch = probeTriggerStepsOf("launch", "EntryAbility", "com.ccswitch.desktop", "", "")
    @Assert(launch.size, 1)
    let l0 = launch[0]
    @Assert(l0.size, 7)
    @Assert(l0[0], "shell")
    @Assert(l0[1], "aa")
    @Assert(l0[2], "start")
    @Assert(l0[3], "-a")
    @Assert(l0[4], "EntryAbility")
    @Assert(l0[5], "-b")
    @Assert(l0[6], "com.ccswitch.desktop")
    let restart = probeTriggerStepsOf("restart", "EntryAbility", "com.ccswitch.desktop", "", "")
    @Assert(restart.size, 2)
    @Assert(restart[0][0], "shell")
    @Assert(restart[0][2], "force-stop")
    @Assert(restart[0][3], "com.ccswitch.desktop")
    @Assert(restart[1][2], "start")
    let dl = probeTriggerStepsOf("deeplink", "EntryAbility", "com.ccswitch.desktop",
        "ccswitch://import?x=1", "")
    @Assert(dl.size, 1)
    @Assert(dl[0].size, 9)
    @Assert(dl[0][7], "-U")
    // URI 必须带单引号进设备 shell，否则 `?`/`&` 会被拆开
    @Assert(dl[0][8], "'ccswitch://import?x=1'")
    // shell：一条 `hdc shell <cmd>`；observe：一条命令都不发（只清日志观察）
    let sh = probeTriggerStepsOf("shell", "", "", "", "aa force-stop com.x")
    @Assert(sh.size, 1)
    @Assert(sh[0].size, 2)
    @Assert(sh[0][1], "aa force-stop com.x")
    @Assert(probeTriggerStepsOf("observe", "", "", "", "").size, 0)
    // click 走坐标点击，不由这里产命令
    @Assert(probeTriggerStepsOf("click", "", "", "", "").size, 0)
    // 包名解析与等待口径
    @Assert(probeTriggerNeedsBundle("launch"), true)
    @Assert(probeTriggerNeedsBundle("restart"), true)
    @Assert(probeTriggerNeedsBundle("deeplink"), true)
    @Assert(probeTriggerNeedsBundle("shell"), false)
    @Assert(probeTriggerNeedsBundle("observe"), false)
    @Assert(probeTriggerWaitMsOf("restart") > probeTriggerWaitMsOf("launch"), true)
}

@Test
public func testProbeSkipsNodesWithInvalidBounds(): Unit {
    // #10：bounds 解析失败的节点坐标是 (0,0,0,0)（面积 0 最小），旧逻辑会优先选它并点到 (0,0)
    let json = "{\"attributes\":{\"bounds\":\"[0,0][1000,2000]\",\"text\":\"\",\"clickable\":\"false\"},\"children\":["
        + "{\"attributes\":{\"bounds\":\"\",\"text\":\"选择文件\",\"clickable\":\"true\"},\"children\":[]},"
        + "{\"attributes\":{\"bounds\":\"oops\",\"text\":\"选择文件\",\"clickable\":\"true\"},\"children\":[]},"
        + "{\"attributes\":{\"bounds\":\"[100,200][400,300]\",\"text\":\"选择文件\",\"clickable\":\"true\"},\"children\":[]}]}"
    let nodes = parseLayoutNodes(json)
    @Assert(nodes.size, 3)
    let hit = match (findNodeByText(nodes, "选择文件")) {
        case Some(n) => n
        case None => return
    }
    @Assert(hit.valid, true)
    @Assert(hit.left, 100)
    @Assert(hit.top, 200)
    let c = clickCentreOf(hit.left, hit.top, hit.right, hit.bottom)
    @Assert(c[0], 250)
    @Assert(c[1], 250)
    // 只有坏节点时：宁可不找（返回 None），也不猜 (0,0)
    let onlyBad = "{\"attributes\":{\"bounds\":\"\",\"text\":\"选择文件\",\"clickable\":\"true\"},\"children\":[]}"
    let badNodes = parseLayoutNodes(onlyBad)
    var hitBad = false
    match (findNodeByText(badNodes, "选择文件")) {
        case Some(_) => hitBad = true
        case None => ()
    }
    @Assert(hitBad, false)
    // 自动枚举候选同样不含坏坐标节点
    @Assert(clickableTextsOf(badNodes, 8).size, 0)
}
