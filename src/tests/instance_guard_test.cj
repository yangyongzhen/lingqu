package lingqu.tests

import lingqu.*

/*
 * 0.39.226 单测：启动守卫（GUI 拒 CLI 参数 + 单实例）。
 *
 * 全是纯函数（AGENTS §3：只测纯函数）——文件读写与进程探测留在 `acquireSingleInstance()` 里，
 * 不在这里模拟。这里钉的是**口径**：
 *   · 只有"除程序名外还有参数"才算命令行调用，双击无参数不许误杀（打错的子命令也拒绝）；
 *   · 单实例是三态（acquire / busy / stale），不许用一个 Bool 表达（§4-63）；
 *   · 拒绝文案必须直接指路 `lingqu-cli.exe`——现场那次误用正是因为两个可执行文件同名。
 */

@Test
public func testCliArgHitOnlyMatchesSubcommands(): Unit {
    // 双击启动：没有参数 ⇒ 不算命令行调用（不许误杀正常启动）
    @Assert(cliArgHitOf(["main.exe"]), "")
    // agent 现场那两种误用形态
    @Assert(cliArgHitOf(["main.exe", "--help"]), "--help")
    @Assert(cliArgHitOf(["main.exe", "-h"]), "-h")
    @Assert(cliArgHitOf(["main.exe", "--list"]), "--list")
    @Assert(cliArgHitOf(["main.exe", "resume", "--path", "."]), "resume")
    // 只带参数没有子命令也拒绝（GUI 本来不接受任何参数，`--path` 一样不该开窗）
    @Assert(cliArgHitOf(["main.exe", "--path", "E:/work"]), "--path")
    // 打错的子命令也拒绝——否则 agent 打错字又静默开一个窗口、又把回合挂住
    @Assert(cliArgHitOf(["main.exe", "buidl"]), "buidl")
    // 空白容错
    @Assert(cliArgHitOf(["main.exe", "  scan  "]), "scan")
    // 有参数但全是空白：仍算异常调用
    @Assert(cliArgHitOf(["main.exe", "   "]), "(空参数)")
    // 同源：CLI 真正的命令名清单里每一个都会命中（清单只有 src/cli.cj 的 CLI_COMMANDS 一处）
    for (n in CLI_COMMANDS) {
        @Assert(cliArgHitOf(["main.exe", n]), n)
    }
}

@Test
public func testGuiCliRefusalPointsToCli(): Unit {
    @Assert(guiCliRefusalOf(""), "")
    let msg = guiCliRefusalOf("resume")
    @Assert(msg.contains("lingqu-cli"), true)
    @Assert(msg.contains("main.exe"), true)
    @Assert(msg.contains("resume"), true)
    // 必须说清"没有开窗"，否则调用方会以为界面起来了
    @Assert(msg.contains("没有打开窗口"), true)
}

@Test
public func testInstanceLockVerdictThreeStates(): Unit {
    @Assert(instanceLockVerdictOf(0, false), "acquire")
    @Assert(instanceLockVerdictOf(1234, true), "busy")
    // 崩溃/被强杀留下的锁：pid 不在了 ⇒ 接管（不能因残留文件把应用永久挡在门外）
    @Assert(instanceLockVerdictOf(1234, false), "stale")
    let busy = instanceBusyMessageOf(4321)
    @Assert(busy.contains("4321"), true)
    @Assert(busy.contains("lingqu-cli"), true)
    @Assert(busy.contains("LINGQU_ALLOW_MULTI"), true)
}

@Test
public func testLockPidOfToleratesGarbage(): Unit {
    @Assert(lockPidOf("12345\n"), 12345)
    @Assert(lockPidOf(""), 0)
    @Assert(lockPidOf("abc"), 0)
    // 非正数一律当"没有锁"（0 / 负数都不是合法 pid）
    @Assert(lockPidOf("-1"), 0)
    @Assert(lockPidOf("\n\n 777 \n"), 777)
}
