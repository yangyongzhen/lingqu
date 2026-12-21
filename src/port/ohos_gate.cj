package lingqu.port

import std.collection.*
import std.fs.*

/*
 * R2-PORT-031（0.39.227，**只报不写**）：应用**源码**里的 Linux 专属门控没有排除鸿蒙。
 *
 * ## 为什么需要（2026-12-13 cc-switch 现场）
 *
 * 鸿蒙的 `target_os` **也是 `"linux"`**（`target_env = "ohos"` 才是鸿蒙的区分点）。
 * 于是应用源码里 `#[cfg(target_os = "linux")]` / `cfg(unix)` 门控的模块照样被编进来，
 * 连带拉桌面图形栈 —— 实测 77 个错误里 23 个 `E0433 cannot find crate 'gtk'`、
 * 12 个集中在 `src/linux_window_geometry.rs`、18 个在 `src/tray_panel/wayland_blur.rs`，
 * 还有 `tauri::tray` / `tauri::menu` / `webkit2gtk` 各若干。
 *
 * 它与 `R2-PORT-020` 是**两个不同层面**：020 收窄的是 `Cargo.toml` 的**依赖段**，
 * 031 查的是**源码里的 `mod` / `cfg` 门控**。020 做完了、源码没跟上，就变成"依赖被摘掉、
 * 引用还在"的连锁报错（diagnose.cj 里那句注释说的正是这个必然结果）。
 *
 * ## 判定口径（纯函数，便于单测）
 *
 * 只在**该文件确实引用 Linux 专属 crate**（gtk / webkit2gtk / wayland / xcb / x11rb / smithay）时
 * 才点名它的 cfg 门控——否则每个工程都有一堆无关的 `cfg(unix)`，报出来就是噪音。
 */

/** 源码里"只在桌面 Linux 上才有"的 crate 特征（鸿蒙上这些一个都没有） */
public func linuxOnlyHintOf(text: String): String {
    for (h in ["webkit2gtk", "gtk", "wayland", "xcb", "x11rb", "smithay"]) {
        if (text.contains(h)) {
            return h
        }
    }
    return ""
}

/** 这一行 cfg 是否已经排除了鸿蒙 */
func cfgExcludesOhosOf(t: String): Bool {
    return t.contains("not(target_env = \"ohos\")") || t.contains("not(target_env=\"ohos\")") ||
        t.contains("target_env = \"ohos\"") || t.contains("target_env=\"ohos\"")
}

/**
 * 这一行 cfg 本身就在**排除** linux（不算缺口）。
 *
 * 认两种写法：① 明确取反 linux / unix（`not(target_os = "linux")`、`not(unix)`）；
 * ② 整体取反里含 linux（`not(any(target_os = "macos", windows, target_os = "linux"))`——
 * cc-switch 试运行实测的第二类）。
 *
 * 不认"`not(` + `unix`"这种粗判：`all(not(test), unix)` 是"非测试的 unix 分支"，
 * 在鸿蒙上照样成立（鸿蒙是 unix），仍是缺口。
 */
func cfgExcludesLinuxOf(t: String): Bool {
    if (t.contains("not(target_os = \"linux\")") || t.contains("not(target_os=\"linux\")") ||
        t.contains("not(unix)")) {
        return true
    }
    // 第二类：整体取反 `not(...)` 内部含 linux / unix。必须按括号配对取 not(...) 的内容——
    // 只看「行里同时有 not( 和 linux」会把 all(not(test), target_os = "linux") 误判成排除（#30）
    let bytes = t.toArray()
    var from: Int64 = 0
    while (from < t.size) {
        let rel = match (t[from..].indexOf("not(")) {
            case Some(v) => v
            case None => -1
        }
        if (rel < 0) {
            return false
        }
        let start = from + rel + 4
        var depth: Int64 = 1
        var i = start
        var close: Int64 = -1
        while (i < Int64(bytes.size)) {
            if (bytes[i] == 40u8) {
                depth += 1
            } else if (bytes[i] == 41u8) {
                depth -= 1
                if (depth == 0) {
                    close = i
                    break
                }
            }
            i += 1
        }
        if (close < 0) {
            return false
        }
        let inner = t[start..close]
        if (inner.contains("linux") || inner.contains("unix")) {
            return true
        }
        from = close + 1
    }
    return false
}

/**
 * 只对测试构建生效的 cfg（`cfg(test)` / `all(test, unix)`）⇒ 与产物无关，不该报。
 *
 * `not(test)` 是"非测试"，不算 test-only（那才是产物要编的）。
 */
func cfgIsTestOnlyOf(t: String): Bool {
    if (!t.contains("test")) {
        return false
    }
    return !t.contains("not(test)")
}

/**
 * 纯函数：这个文件里"该排鸿蒙却没排"的 cfg 行（`行号: 原文摘要`）；文件不碰 Linux 专属 crate 时给空。
 */
public func linuxGateGapsInFileOf(rel: String, text: String): ArrayList<String> {
    let out = ArrayList<String>()
    if (linuxOnlyHintOf(text).size == 0) {
        return out
    }
    let lines = text.split("\n")
    var i = 0
    while (i < lines.size) {
        let t = lines[i].trimAscii()
        if (t.startsWith("#[cfg(") && !cfgExcludesOhosOf(t) && !cfgExcludesLinuxOf(t) && !cfgIsTestOnlyOf(t)) {
            let linuxGated = t.contains("target_os = \"linux\"") || t.contains("target_os=\"linux\"") ||
                t.contains("unix")
            if (linuxGated) {
                out.add("${rel}:${i + 1}  ${t}")
            }
        }
        i += 1
    }
    return out
}

/**
 * 纯函数：文件里**没有任何 cfg 门控**的 `mod X;` 声明（返回模块名）。
 *
 * 门控只看紧邻的上一行非空行——`#[cfg(...)]` 贴着 `mod` 是 Rust 里唯一的写法。
 */
public func ungatedModuleDeclsOf(text: String): ArrayList<String> {
    let out = ArrayList<String>()
    let lines = text.split("\n")
    var i = 0
    while (i < lines.size) {
        let t = lines[i].trimAscii()
        if ((t.startsWith("mod ") || t.startsWith("pub mod ")) && t.endsWith(";") && !t.contains("{")) {
            var j = i - 1
            var gated = false
            while (j >= 0) {
                let p = lines[j].trimAscii()
                if (p.size > 0) {
                    gated = p.startsWith("#[cfg(")
                    break
                }
                j -= 1
            }
            if (!gated) {
                var name = t
                if (name.startsWith("pub mod ")) {
                    name = name[8..name.size]
                } else {
                    name = name[4..name.size]
                }
                name = name[0..(name.size - 1)].trimAscii()
                if (name.size > 0) {
                    out.add(name)
                }
            }
        }
        i += 1
    }
    return out
}

/** 模块名 → 同目录下的候选文件（`X.rs` 或 `X/mod.rs`）；都没有给空串 */
func moduleFileOf(dir: String, name: String): String {
    let one = "${dir}/${name}.rs"
    if (exists(Path(one))) {
        return one
    }
    let two = "${dir}/${name}/mod.rs"
    if (exists(Path(two))) {
        return two
    }
    return ""
}

/** 文件所在目录（不含末尾分隔符）；没有分隔符给空串 */
public func dirOfPath(p: String): String {
    let b = p.toArray()
    var i = b.size - 1
    while (i >= 0) {
        if (b[i] == 47) {
            return p[0..i]
        }
        i -= 1
    }
    return ""
}

/**
 * R2-PORT-031 的产出：只报不写（`applied=false`）。
 *
 * `needsHuman=false`：这一条 agent **自己能判**（补一个 `not(target_env = "ohos")` 或删掉该模块
 * 的引用即可），不该计进 A3 人工介入。
 */
public func linuxGateGapOutcome(srcDir: String): RuleOutcome {
    let o = RuleOutcome("R2-PORT-031", false, "", "", "")
    o.tier = T_GUIDE
    if (!exists(Path(srcDir))) {
        o.note = "找不到 src 目录——不适用"
        return o
    }
    let files = ArrayList<String>()
    collectRsInto(srcDir, files, 0)
    let gaps = ArrayList<String>()
    let prefix = srcDir + "/"
    for (f in files) {
        var text = ""
        try {
            text = String.fromUtf8(File.readFrom(f))
        } catch (e: Exception) {
            continue
        }
        var rel = f
        if (rel.startsWith(prefix)) {
            rel = rel[prefix.size..rel.size]
        }
        for (g in linuxGateGapsInFileOf(rel, text)) {
            gaps.add(g)
        }
        // 无门控的 `mod X;`：只有当 X 的模块文件真的引用了 Linux 专属 crate 才算缺口
        let dir = dirOfPath(f)
        for (name in ungatedModuleDeclsOf(text)) {
            let mf = moduleFileOf(dir, name)
            if (mf.size == 0) {
                continue
            }
            var mtext = ""
            try {
                mtext = String.fromUtf8(File.readFrom(mf))
            } catch (e: Exception) {
                continue
            }
            let hint = linuxOnlyHintOf(mtext)
            if (hint.size > 0) {
                gaps.add("${rel}: `mod ${name};` 没有 cfg 门控，而 ${name}.rs 引用了 ${hint}")
            }
        }
    }
    if (gaps.size == 0) {
        o.note = "源码里没有\"Linux 专属且没排除鸿蒙\"的门控——不适用"
        return o
    }
    var shown = ""
    var n: Int64 = 0
    for (g in gaps) {
        if (n >= 6) {
            break
        }
        if (shown.size > 0) {
            shown += "；"
        }
        shown += g
        n += 1
    }
    o.note = "鸿蒙的 `target_os` **也是 linux**，所以 `cfg(target_os = \"linux\")` / `cfg(unix)` " +
        "门控的代码会在鸿蒙上被编进来（连带拉 gtk / webkit2gtk / tauri::tray 一族）：" +
        "共 **${gaps.size} 处** —— ${shown}" +
        (if (gaps.size > n) { "；…（其余 ${gaps.size - n} 处同类）" } else { "" }) +
        "。处置：把这些门控改成 `cfg(all(…, not(target_env = \"ohos\")))`（`mod` 声明与调用点成对改），" +
        "改完重跑 build（2026-12-13 cc-switch：77 个错误里 23 个 gtk / 18 个 wayland_blur 全是这一族）"
    return o
}
