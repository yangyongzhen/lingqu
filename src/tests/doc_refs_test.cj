package lingqu.tests

import lingqu.*
import std.collection.*
import std.fs.*
import stdx.encoding.json.*

/*
 * 0.39.240（issue #36）单测：鸿蒙文档↔补丁关联（事实层落档 `.lingqu/refs/<工程>.json`）。
 *
 * 守的口径：
 *   ① body 三种形态（单对象 / 数组 / {items}）都认；缺字段宽容但 `adopted:false` 必须保留；
 *   ② 同 docId+api+patch 幂等覆盖更新，不重复堆；
 *   ③ 「采用」与「检索后未采用」分开计数/分行，不混；
 *   ④ 复查匹配补丁位置/文件/API，并带出原文摘录 + verify 设备验证记录（没命中就如实说没有）；
 *   ⑤ 没有记录时返回空、不编数字。
 */

func docRefFixture(docId: String, api: String, patch: String, adopted: Bool): DocRef {
    let r = DocRef()
    r.docId = docId
    r.docTitle = "测试文档"
    r.api = api
    r.patch = patch
    r.adopted = adopted
    return r
}

@Test
public func testParseDocRefBodyForms(): Unit {
    // 单对象：adopted 缺省当采用；files 接受字符串数组
    let single = "{\"docId\":\"doc-1\",\"api\":\"ohos.permission.READ_PASTEBOARD\"," +
        "\"files\":[\"a.rs\",\"b.ets\"],\"patch\":\"R2-PORT-019\"}"
    let one = parseDocRefBody(single)
    @Assert(one.size, 1)
    @Assert(one[0].docId, "doc-1")
    @Assert(one[0].api, "ohos.permission.READ_PASTEBOARD")
    @Assert(one[0].files.size, 2)
    @Assert(one[0].adopted, true)

    // 数组 + 显式 adopted:false（检索后未采用）
    let arr = "[{\"docId\":\"doc-2\",\"api\":\"PasteButton\",\"adopted\":false,\"note\":\"未采用\"}," +
        "{\"docId\":\"doc-3\",\"api\":\"x\",\"files\":\"c.rs\",\"adopted\":true}]"
    let two = parseDocRefBody(arr)
    @Assert(two.size, 2)
    @Assert(two[0].adopted, false)
    @Assert(two[0].note, "未采用")
    @Assert(two[1].files.size, 1)
    @Assert(two[1].files[0], "c.rs")

    // {items:[…]} 也认；坏 JSON / 空串返回空表，不抛
    let wrapped = parseDocRefBody("{\"items\":[{\"docId\":\"doc-4\"}]}")
    @Assert(wrapped.size, 1)
    @Assert(parseDocRefBody("not json").size, 0)
    @Assert(parseDocRefBody("").size, 0)
}

@Test
public func testDocRefsJsonRoundTrip(): Unit {
    let items = ArrayList<DocRef>()
    let r = docRefFixture("doc-round", "api-x", "lib.rs:10", false)
    r.docUrl = "https://example.invalid/doc"
    r.excerpt = "原文一句话"
    r.verifyRef = ".lingqu/verify/p.json#platform-api"
    items.add(r)
    let json = renderDocRefsJson("demo", items)
    @Assert(json.contains(REFS_SCHEMA), true)
    let back = parseDocRefsJson(json)
    @Assert(back.size, 1)
    @Assert(back[0].docId, "doc-round")
    @Assert(back[0].api, "api-x")
    @Assert(back[0].patch, "lib.rs:10")
    @Assert(back[0].adopted, false)
    @Assert(back[0].excerpt, "原文一句话")
    @Assert(back[0].verifyRef, ".lingqu/verify/p.json#platform-api")
    // 空文本 / 垃圾不抛、给空表
    @Assert(parseDocRefsJson("").size, 0)
    @Assert(parseDocRefsJson("{oops").size, 0)
}

@Test
public func testMergeDocRefsIdempotent(): Unit {
    let existing = ArrayList<DocRef>()
    existing.add(docRefFixture("doc-a", "api-a", "p1", true))
    let incoming = ArrayList<DocRef>()
    incoming.add(docRefFixture("doc-a", "api-a", "p1", false))
    incoming.add(docRefFixture("doc-b", "api-b", "p2", true))
    let merged = mergeDocRefs(existing, incoming)
    @Assert(merged.size, 2)
    // 同键覆盖：adopted 更新为 false，不重复堆
    @Assert(merged[0].docId, "doc-a")
    @Assert(merged[0].adopted, false)
    @Assert(merged[1].docId, "doc-b")
    // 再合并同一批仍两条（幂等）
    @Assert(mergeDocRefs(merged, incoming).size, 2)
}

@Test
public func testAdoptedAndUnadoptedSeparated(): Unit {
    let items = ArrayList<DocRef>()
    items.add(docRefFixture("d1", "api1", "p1", true))
    items.add(docRefFixture("d2", "api2", "p2", true))
    items.add(docRefFixture("d3", "api3", "p3", false))
    @Assert(docRefsAdoptedCount(items), 2)
    @Assert(docRefsUnadoptedCount(items), 1)
    let summary = docRefsSummaryLine(items)
    @Assert(summary.contains("采用 2"), true)
    @Assert(summary.contains("检索未采用 1"), true)
    let adoptedLine = docRefsAdoptedLine(items)
    @Assert(adoptedLine.contains("采用 2 条"), true)
    // 未采用单独一行，且不把未采用文档混进采用行
    let unadoptedLine = docRefsUnadoptedLine(items)
    @Assert(unadoptedLine.contains("检索后未采用"), true)
    @Assert(unadoptedLine.contains("测试文档"), true)
    // 空表不编数字
    @Assert(docRefsSummaryLine(ArrayList<DocRef>()), "")
    @Assert(docRefsAdoptedLine(ArrayList<DocRef>()), "")
    @Assert(docRefsUnadoptedLine(ArrayList<DocRef>()), "")
}

@Test
public func testMatchDocRefsByPatchOrFileOrApi(): Unit {
    let items = ArrayList<DocRef>()
    let r = docRefFixture("doc-x", "ohos.permission.READ_PASTEBOARD", "R2-PORT-019", true)
    let rf = ArrayList<String>()
    rf.add("src-tauri/src/ohos_bridge.rs")
    r.files = rf
    items.add(r)
    items.add(docRefFixture("doc-y", "api-y", "other", true))
    @Assert(matchDocRefsOf(items, "R2-PORT-019").size, 1)
    @Assert(matchDocRefsOf(items, "ohos_bridge.rs").size, 1)
    @Assert(matchDocRefsOf(items, "READ_PASTEBOARD").size, 1)
    @Assert(matchDocRefsOf(items, "doc-x").size, 1)
    @Assert(matchDocRefsOf(items, "不存在的关键字").size, 0)
    // 空 query 不匹配（别把"没给关键字"当成"全命中"）
    @Assert(matchDocRefsOf(items, "").size, 0)
}

@Test
public func testVerifyHitsAndReviewText(): Unit {
    let refs = ArrayList<DocRef>()
    let r = docRefFixture("alliance/doc", "ohos.permission.READ_PASTEBOARD", "read_clipboard", true)
    let rf = ArrayList<String>()
    rf.add("src-tauri/src/ohos_bridge.rs")
    r.files = rf
    r.excerpt = "ohos.permission.READ_PASTEBOARD是受限的user_grant权限"
    r.verifyRef = ".lingqu/verify/EcoPaste.json#platform-api"
    refs.add(r)
    let verifyJson = "{\"schema\":\"lingqu/verify/v1\",\"items\":[" +
        "{\"id\":\"platform-api\",\"title\":\"平台限制\",\"verdict\":\"limit\"," +
        "\"note\":\"clipboard / ohos.permission.READ_PASTEBOARD 声明即拒装\",\"evidence\":[\"9568289\",\"ohos_bridge.rs\"]}," +
        "{\"id\":\"events\",\"title\":\"事件\",\"verdict\":\"pass\",\"note\":\"无关\",\"evidence\":[]}]}"
    let hits = verifyHitsForDocRefsOf(JsonValue.fromStr(verifyJson), refs, "read_clipboard")
    @Assert(hits.size, 1)
    @Assert(hits[0].id, "platform-api")
    @Assert(hits[0].verdict, "limit")
    let text = renderDocRefReviewText("EcoPaste", "read_clipboard", refs, hits)
    @Assert(text.contains("alliance/doc"), true)
    @Assert(text.contains("原文摘录"), true)
    @Assert(text.contains("user_grant"), true)
    @Assert(text.contains("platform-api"), true)
    // 没匹配关联 / 没验证记录都如实写"没有"，不编
    let none = renderDocRefReviewText("EcoPaste", "不存在", ArrayList<DocRef>(), ArrayList<VerifyHit>())
    @Assert(none.contains("没有匹配的文档关联记录"), true)
    @Assert(none.contains("没有匹配到设备验证记录"), true)
}

@Test
public func testAppendDocRefsRoundTrip(): Unit {
    // 动作层（写盘）：同键追加幂等 + 读回；目录不可写则跳过，不造假
    let dir = ".lingqu/tmp-test-docrefs"
    try {
        if (!exists(Path(dir))) {
            Directory.create(Path(dir), recursive: true)
        }
        let stale = Path(refsPathOf(dir, "probe-refs"))
        if (exists(stale)) {
            remove(stale)
        }
    } catch (e: Exception) {
        let _ = e
        return
    }
    let incoming = ArrayList<DocRef>()
    incoming.add(docRefFixture("doc-disk", "api-disk", "p-disk", true))
    let first = appendDocRefs(dir, "probe-refs", incoming, "2026-12-23T00:00:00+08:00")
    @Assert(first.startsWith("saved:"), true)
    let second = appendDocRefs(dir, "probe-refs", incoming, "2026-12-23T00:00:01+08:00")
    @Assert(second.startsWith("saved:"), true)
    let back = loadDocRefs(dir, "probe-refs")
    @Assert(back.size, 1)
    @Assert(back[0].docId, "doc-disk")
    // 空列表直接拒绝，不写盘
    @Assert(appendDocRefs(dir, "probe-refs", ArrayList<DocRef>(), "").startsWith("error:"), true)
}

@Test
public func testRefsUiThreePlaceLinkageAndWhitelist(): Unit {
    // §2.2 三处联动：main.cj 注册 × capabilities 放行 × 页面 invoke；**界面卡片字段白名单**两处同源（§4-60）
    let mainSrc = String.fromUtf8(File.readFrom("src/main.cj"))
    let htmlSrc = String.fromUtf8(File.readFrom("assets/ui/index.html"))
    let capsSrc = String.fromUtf8(File.readFrom("assets/capabilities/default.json"))
    @Assert(mainSrc.contains("app.register(\"t2h:refs\", RefsCommand())"), true)
    @Assert(capsSrc.contains("\"t2h:refs\""), true)
    @Assert(htmlSrc.contains("invoke('t2h:refs'"), true)
    // ④ / ⑦ 两张卡片与探针的锚点必须在页面里
    @Assert(htmlSrc.contains("id=\"refsPortCard\""), true)
    @Assert(htmlSrc.contains("id=\"rpRefsCard\""), true)
    @Assert(htmlSrc.contains("mode === 'refs'"), true)
    // 前后端字段必须两处一起有（漏一处会被静默丢弃，§4-60）
    let fields = ["refsPortLoaded", "refsPortCount", "refsPortAdopted", "refsPortUnadopted",
        "refsPortCards", "refsPortOpen", "refsPortNote", "refsReportLoaded", "refsReportCount",
        "refsReportAdopted", "refsReportUnadopted", "refsReportCards", "refsReportOpen",
        "refsReportFold", "refsReportSum", "refsReviewed", "refsProbe", "refsProbeFail"]
    for (f in fields) {
        @Assert(htmlSrc.contains(f + ":"), true)
        @Assert(mainSrc.contains("o.put(\"" + f + "\""), true)
    }
}

@Test
public func testBackfillSampleIsRealAndSeparatesUnadopted(): Unit {
    // 仓库里的真实回填样例（#36：0.39.133 EcoPaste 剪贴板 KMS 检索）必须能被解析且未采用单独标明
    let text = readTextOrEmpty("samples/evidence/refs-ecopaste-clipboard.json")
    @Assert(text.size > 0, true)
    let items = parseDocRefsJson(text)
    @Assert(items.size, 2)
    @Assert(docRefsAdoptedCount(items), 1)
    @Assert(docRefsUnadoptedCount(items), 1)
    @Assert(items[0].docId.contains("get-pastedata-permission-guidelines"), true)
    @Assert(items[0].adopted, true)
    @Assert(items[1].adopted, false)
}
