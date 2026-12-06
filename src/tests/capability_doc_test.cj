package lingqu.tests

import lingqu.*
import std.collection.*
import std.fs.*

/*
 * 0.39.194 单测：A4 能力位矩阵（需求追踪 R-3）。
 *
 * 三条要钉住的东西：
 *   ① **口径**：可用率 = app / (app + limit)；`unknown` 不进分母，但必须在结论里被点名
 *      （"没测"不等于"不能"，§4-63 第三态：跑了但没测到）。
 *   ② **清单合法**：处置只能是 app/limit/unknown，域/项不许空——否则界面与报告会显示空行。
 *   ③ **文档与清单同源**：`docs/A4能力位矩阵.md` 必须逐项列出清单里的每个能力位，
 *      清单加了项而文档没加 ⇒ 当场红（§4-166：同一份知识写两处就必须有一条能红的断言）。
 */

@Test
public func testCapabilityDispositionsAreValid(): Unit {
    let items = capabilityCatalog()
    @Expect(items.size > 0)
    for (it in items) {
        @Expect(it.domain.size > 0)
        @Expect(it.item.size > 0)
        let ok = it.disposition == "app" || it.disposition == "limit" || it.disposition == "unknown"
        @Expect(ok)
    }
}

@Test
public func testCapabilityVerdictMath(): Unit {
    let items = ArrayList<CapItem>()
    items.add(CapItem("域", "可用项", "w", "o", "app", "", ""))
    items.add(CapItem("域", "可用项2", "w", "o", "app", "", ""))
    items.add(CapItem("域", "限制项", "w", "o", "limit", "", ""))
    items.add(CapItem("域", "未测项", "w", "o", "unknown", "", ""))
    let v = capabilityVerdictOf(items.toArray())
    @Expect(v.total == 4)
    @Expect(v.app == 2)
    @Expect(v.limit == 1)
    @Expect(v.unknown == 1)
    // 未测不进分母：2/(2+1) = 67%
    @Expect(v.tested == 3)
    @Expect(v.ratePercent == 67)
    // 结论里必须同时出现"未测"的条数，否则读者只看到百分比
    let s = capabilitySummaryTextOf(v)
    @Expect(s.contains("67%"))
    @Expect(s.contains("1 项未测"))
}

@Test
public func testCapabilityVerdictAllUnknownIsNoConclusion(): Unit {
    let items = ArrayList<CapItem>()
    items.add(CapItem("域", "未测1", "w", "o", "unknown", "", ""))
    items.add(CapItem("域", "未测2", "w", "o", "unknown", "", ""))
    let v = capabilityVerdictOf(items.toArray())
    @Expect(v.tested == 0)
    // 全未测时不能给 0%（那会被读成"全都不能用"）
    @Expect(v.ratePercent == -1)
    @Expect(capabilitySummaryTextOf(v).contains("不作结论"))
}

@Test
public func testCapabilityDocListsEveryItem(): Unit {
    let docPath = "docs/A4能力位矩阵.md"
    @Expect(exists(Path(docPath)))
    let doc = String.fromUtf8(File.readFrom(docPath))
    for (it in capabilityCatalog()) {
        let row = "| ${it.domain} | ${it.item} |"
        @Expect(doc.contains(row))
    }
}
