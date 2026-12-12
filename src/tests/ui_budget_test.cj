package lingqu.tests

import std.fs.*

/**
 * 0.39.224：自动迁移的**轮次预算不许在页面里写死**。
 *
 * 现场（2026-12-12 界面全流程实测）：`startAiPort` 里 `var budget = 40;`，而
 * `t2h:autoport_start` 拿到 budget 后会 `cjh_settings_save` 把它写回 cjh 的 `maxIterations`。
 * 于是——用户或 agent 抬过的预算（那天抬到 120）**每重起一轮就被打回 40**，首轮 41/40 就耗尽；
 * 而当时 agent 已经把 4 个编译错修到 `errors=0`，只差一次重编，白等一轮。
 *
 * 判据（两条都要）：
 *   ① 写死的 `var budget = 40;` 必须消失（否则又会被打回）；
 *   ② 必须沿用引擎现值 `(CJ.maxIterations || 40)`，与设置里看到的数字一致。
 */
@Test
public func testAutoportBudgetComesFromEngineSetting(): Unit {
    let html = String.fromUtf8(File.readFrom("assets/ui/index.html"))
    @Assert(html.contains("var budget = 40;"), false)
    @Assert(html.contains("var budget = (CJ.maxIterations || 40);"), true)
}
