package lingqu

import std.convert.*   // Int64.parse（解析锁文件里的 pid）
import std.env.*       // getCommandLine / getProcessId / getVariable
import std.fs.*        // exists / File.writeTo
import std.process.*   // findProcess（判锁持有者是否还活着）

/*
 * 启动守卫（0.39.226）：解决「迁移过程中又弹出一个灵渠界面」的现场。
 *
 * ## 现象与根因（2026-12-13 cc-switch 迁移实测）
 *
 * 内置 agent 把**打包版 GUI 的 main.exe** 当成 CLI 调用：
 *   `dist/lingqu-0.39.223-win-x64-full/main.exe resume --path .`、`... main.exe --help`
 * 那个目录里只有 GUI（README + main.exe），CLI 在 `%LOCALAPPDATA%\lingqu\cjh\lingqu-cli.exe`。
 * 而 GUI：① 不读 argv（收到 `resume`/`--help` 照建窗口）；② 没有单实例保护 ⇒ 每调一次就多一个
 * 窗口，多出来的实例还复用同一个 cjh（8765），于是 agent 的回合被卡死（`--help` 那次 60s 超时）。
 *
 * ## 两道闸（都在业务层，不必改 cj-tauri 生成的 launcher）
 *
 * ① **GUI 拒绝命令行参数**：argv（`getCommandLine()`）里除程序名外**只要还有参数**就
 *    打印「请用 lingqu-cli.exe」并 `exit(2)`，**不建窗口**。
 *    为什么按"有参数"而不是"认出子命令"：GUI 本来一个参数都不接受，连打错的子命令名
 *    （`buidl`）也该拒绝——否则 agent 打错字就又静默开一个窗口、又把回合挂住。
 *    判据是 `args.size > 1`，双击启动（无参数）不受影响。
 * ② **单实例**：`%LOCALAPPDATA%\lingqu\instance.lock` 里写自己的 pid；启动时若锁里的 pid 还活着
 *    ⇒ 打印「已在运行（PID n）」并 `exit(2)`。持有者已退出（崩溃/被杀）⇒ 记 `stale` 并接管。
 *    显式放行开关：`LINGQU_ALLOW_MULTI=1`（并行开发/自动化要同时起两个时用）。
 *
 * 判据都做成**纯函数**（AGENTS §3：只测纯函数）：文件与进程探测留在 `acquireSingleInstance()` 里。
 */

/**
 * 纯函数：argv 里"命令行调用"的证据——除程序名外**还有参数**就把第一个非空参数返回，
 * 没有参数给空串（= 正常双击启动）。
 *
 * 为什么不比对子命令名：GUI 一个参数都不接受，所以判据取最宽的那条——只要带了参数就不开窗。
 * 打错的子命令（`buidl`）也被挡住，否则 agent 打错字又静默开一个窗口、又把回合挂住。
 * 命令名清单只在 `src/cli.cj` 的 `CLI_COMMANDS` 一处（这里不再抄一份，§4-33）。
 */
public func cliArgHitOf(args: Array<String>): String {
    if (args.size <= 1) {
        return ""
    }
    var i = 1
    while (i < args.size) {
        let a = args[i].trimAscii()
        if (a.size > 0) {
            return a
        }
        i += 1
    }
    // 有参数但全是空白：仍然算异常调用（空参也不该开窗）
    return "(空参数)"
}

/**
 * 纯函数：被认成 CLI 调用时的提示（要能直接照着跑，所以给两条绝对路径）。
 *
 * 为什么非得说清：agent 之所以调到 GUI，就是因为两个可执行文件**同名**都叫 `main.exe`
 * （CLI 的 cjpm 产物也叫 main.exe），只靠文件名分不出来。
 */
public func guiCliRefusalOf(hit: String): String {
    if (hit.size == 0) {
        return ""
    }
    return "灵渠迁移台：收到命令行参数 \"${hit}\"，但当前可执行文件是**桌面界面**（main.exe）——" +
        "它不处理命令，本次直接退出、**没有打开窗口**。\n" +
        "要跑迁移命令请用 lingqu-cli.exe（不是 main.exe）：\n" +
        "  Windows: %LOCALAPPDATA%\\lingqu\\cjh\\lingqu-cli.exe ${hit} --path <工程目录>\n" +
        "  仓库内:  cli/target/release/bin/main.exe ${hit} --path <工程目录>   （同名，但它是 CLI）\n" +
        "用法总览：lingqu-cli.exe --help"
}

/** 纯函数：锁文件里的 pid（只认第一行；空/坏内容/非正数一律 0） */
public func lockPidOf(text: String): Int64 {
    for (raw in text.split("\n")) {
        let t = raw.trimAscii()
        if (t.size > 0) {
            try {
                let v = Int64.parse(t)
                if (v > 0) {
                    return v
                }
            } catch (e: Exception) {
                let _ = e
            }
            return 0
        }
    }
    return 0
}

/**
 * 纯函数：单实例三态（§4-63：别用一个 Bool 表达三件事）。
 *
 * - `acquire`：没有锁 / 锁内容无效 ⇒ 我自己写锁；
 * - `busy`：锁里的 pid 还活着 ⇒ 已有实例，本次退出；
 * - `stale`：锁里的 pid 已经不在了（崩溃/被强杀）⇒ 接管，不能因为残留文件把应用永久挡在门外。
 */
public func instanceLockVerdictOf(lockPid: Int64, alive: Bool): String {
    if (lockPid <= 0) {
        return "acquire"
    }
    if (alive) {
        return "busy"
    }
    return "stale"
}

/** 纯函数：已有实例时的提示（同样要把 lingqu-cli 与 main.exe 的区别说清） */
public func instanceBusyMessageOf(pid: Int64): String {
    return "灵渠迁移台已经在运行（PID ${pid}），本次启动已退出、**没有打开第二个窗口**。\n" +
        "同一时刻只允许一个界面实例：两个实例会抢同一个 cjh 引擎（127.0.0.1:8765），回合会卡死。\n" +
        "要跑迁移命令请用 lingqu-cli.exe（不是 main.exe）：\n" +
        "  %LOCALAPPDATA%\\lingqu\\cjh\\lingqu-cli.exe --help\n" +
        "确实要并行开多个界面：设 LINGQU_ALLOW_MULTI=1 再启动。"
}

/** 实例锁文件的位置（挂在唯一的本地目录构造点下，§4-33）；拿不到基础目录回空串 */
func instanceLockPath(): String {
    let dir = lingquLocalDir()
    if (dir.size == 0) {
        return ""
    }
    return dir + cjhPathSep() + "instance.lock"
}

/** 进程是否还活着；进程不存在时 `findProcess` 会抛 ProcessException ⇒ 那就是"没了" */
func pidAliveOf(pid: Int64): Bool {
    if (pid <= 0) {
        return false
    }
    try {
        return findProcess(pid).isAlive()
    } catch (e: Exception) {
        let _ = e
        return false
    }
}

/**
 * 取得单实例权：**空串 = 可以继续**，非空 = 拒绝原因（调用方打印后退出）。
 *
 * 边界（都是"宁可放行也别把应用卡死"）：拿不到本地目录、锁文件读写失败 ⇒ 放行；
 * 只有"锁里的 pid 明确还活着"才拒绝。
 */
public func acquireSingleInstance(): String {
    // 显式放行开关（并行开发 / 自动化要同时起两个界面时用；判据是明确等值，不做默认真值，§4-136）
    match (getVariable("LINGQU_ALLOW_MULTI")) {
        case Some(v) =>
            if (v.trimAscii() == "1") {
                return ""
            }
        case None => ()
    }
    let path = instanceLockPath()
    if (path.size == 0) {
        return ""
    }
    let self = getProcessId()
    var existing: Int64 = 0
    if (exists(path)) {
        existing = lockPidOf(readTextOrEmpty(path))
    }
    let alive = existing > 0 && existing != self && pidAliveOf(existing)
    if (instanceLockVerdictOf(existing, alive) == "busy") {
        return instanceBusyMessageOf(existing)
    }
    try {
        let parent = parentDirOf(path)
        if (parent.size > 0) {
            ensureDirOf(parent)
        }
        File.writeTo(path, "${self}\n".toArray())
    } catch (e: Exception) {
        // 写不了锁文件就放行：辅助文件不该把应用挡在启动阶段
        let _ = e
    }
    return ""
}

/**
 * 启动守卫总入口（`build()` 一进来就调）：先判"这是不是 CLI 调用"，再判单实例。
 * 返回空串表示可以建窗口；非空是**要打印并退出**的原因。
 */
public func startupRefusalOf(args: Array<String>): String {
    let hit = cliArgHitOf(args)
    if (hit.size > 0) {
        return guiCliRefusalOf(hit)
    }
    return acquireSingleInstance()
}
