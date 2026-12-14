package lingqu.port

import std.collection.*
import std.fs.*

/*
 * R2-PORT-032 / R2-PORT-033（0.39.228，**只报不写**）：鸿蒙上"桌面 API 的调用点没门控"这一族。
 *
 * ## 现场（2026-12-13 cc-switch，一次 25 个错误）
 *
 * | 错误 | 条数 | 出处 |
 * |---|---|---|
 * | `E0432 unresolved import tauri_plugin_dialog` / `tauri::tray` / `tauri::menu` | 7 | `use` 还在 |
 * | `E0599 no method dialog / tray_by_id / maximizable / unminimize` | 15 | 调用点还在 |
 * | `E0425/E0433 cannot find function/const X` | 3 | 定义被 cfg 掉、调用点还在 |
 *
 * 前两行是 **032**：依赖段/模块已按桌面专属处理（025/026/031 做过了），但**调用点**没跟着门控；
 * 第三行是 **033**：只门控了一半——定义被 `not(target_env = "ohos")` 掉，引用还在。
 *
 * 为什么这两条必须做成规则：它们是**机械可判**的（API 名固定、cfg 属性位置固定），
 * 而 agent 在真机上是用"读源码 + 猜"来处理它们的——2026-12-13 那一轮 632 次 bash 只编了 4 次。
 */

/** 桌面专属 API 特征词（鸿蒙侧要么没有该 crate，要么该方法只存在于 `#[cfg(desktop)]` 实现里） */
public func desktopApiTokens(): Array<String> {
    return [
        "tauri_plugin_dialog", "tauri::tray", "tauri::menu",
        "tray_by_id(", ".dialog(", ".maximizable(", ".minimizable(",
        ".unminimize(", ".set_decorations(", ".set_fullscreen(", ".maximize("
    ]
}

/** 这一行命中哪个桌面 API 特征（空串=没命中） */
public func desktopApiHitOf(line: String): String {
    for (t in desktopApiTokens()) {
        if (line.contains(t)) {
            return t
        }
    }
    return ""
}

/** 这一行是不是一个条目（属性/条目边界判断用） */
func isItemLineOf(t: String): Bool {
    let prefixes = ["pub(crate) fn ", "pub fn ", "fn ", "pub const ", "const ", "pub static ",
        "static ", "pub struct ", "struct ", "pub enum ", "enum ", "pub mod ", "mod ",
        "pub use ", "use ", "impl "]
    for (p in prefixes) {
        if (t.startsWith(p)) {
            return true
        }
    }
    return false
}

/**
 * 纯函数：这一行所属条目**上面紧邻的** cfg 属性（没有就给空串）。
 *
 * 语义（0.39.228 两轮用例逼出来的）：
 *   · 从调用点往上走，**跨过一个条目签名**（`fn` / `const` / `use` / `impl` …）之后，
 *     紧接着的那个 `#[cfg(...)]` 才是这条目的属性 ⇒ 返回它；
 *   · 若跨过条目签名后先遇到的是**另一个条目**（说明上一段属于别的条目）⇒ 返回空串（=没门控）；
 *   · 遇到上一个条目结束的 `}` ⇒ 返回空串。
 *
 * 之前两版都错过：一版"遇签名就停"（函数上方的 cfg 找不到），一版"一直往上找"（把上一条目的
 * cfg 当成本条目的，`CONFIG_LIBRARY_DIR` 那条用例因此漏报）。
 */
func nearestCfgAboveOf(lines: Array<String>, i: Int64, window: Int64): String {
    // 若这一行本身就是条目签名（`fn xxx(` / `const XXX` / `use ...`），那么**直接写在上方的 cfg**
    // 就是它的属性——此时从一开始就算"已跨过条目签名"。
    var crossedItem = isItemLineOf(lines[i].trimAscii())
    var j = i - 1
    var steps: Int64 = 0
    while (j >= 0 && steps < window) {
        let t = lines[j].trimAscii()
        if (t.startsWith("#[cfg(")) {
            if (crossedItem) {
                return t
            }
            // 属性在条目签名之前出现 ⇒ 中间没经过签名，不是本条目所属
            return ""
        }
        if (isItemLineOf(t)) {
            if (crossedItem) {
                return ""
            }
            crossedItem = true
            j -= 1
            steps += 1
            continue
        }
        if (t == "}") {
            return ""
        }
        j -= 1
        steps += 1
    }
    return ""
}

/**
 * 纯函数：R2-PORT-032 的判定——桌面 API 的**调用点**没有排除鸿蒙。
 *
 * 返回 `行号: 原文` 列表；该行所在条目已经写出 `not(target_env = "ohos")` 的不报。
 */
public func desktopApiGateGapsOf(rel: String, text: String): ArrayList<String> {
    let out = ArrayList<String>()
    let lines = text.split("\n")
    var i = 0
    while (i < lines.size) {
        let t = lines[i].trimAscii()
        // 只看代码行：注释里的示例不算
        if (!t.startsWith("//") && !t.startsWith("/*") && !t.startsWith("*")) {
            let hit = desktopApiHitOf(t)
            if (hit.size > 0) {
                let cfg = nearestCfgAboveOf(lines, i, 40)
                let gated = cfg.size > 0 && (cfg.contains("not(target_env = \"ohos\")") ||
                    cfg.contains("not(target_env=\"ohos\")"))
                if (!gated) {
                    out.add("${rel}:${i + 1}  ${hit}  ← ${t}")
                }
            }
        }
        i += 1
    }
    return out
}

/** 标识符字符（字母/数字/下划线） */
func isIdentByteOf(c: Byte): Bool {
    return (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || (c >= 48 && c <= 57) || c == 95
}

/**
 * 这一行里有没有**按词边界**出现的 `word`。
 *
 * 为什么要按边界：只认 `name(` / `name::` 会漏掉 `CONFIG_LIBRARY_DIR` 这种**裸标识符整行引用**；
 * 反过来只做子串匹配又会把 `name_extra` 当成 `name`。
 *
 * **实现必须全程按字节比较**（0.39.228 现场）：源文件里有中文注释时，在 `String` 上按字节下标切片
 * （`line[i..i+n]`）会切在多字节字符中间，Cangjie 直接抛
 * `IllegalArgumentException: Invalid utf8 byte sequence`，整个 `port` 挂掉
 * （cc-switch 的 `claude_desktop_config.rs` 就是这么把 `port` 打死的）。
 */
public func hasWordOf(line: String, word: String): Bool {
    if (word.size == 0) {
        return false
    }
    let b = line.toArray()
    let w = word.toArray()
    if (b.size < w.size) {
        return false
    }
    var i = 0
    while (i + w.size <= b.size) {
        var k = 0
        var matched = true
        while (k < w.size) {
            if (b[i + k] != w[k]) {
                matched = false
                break
            }
            k += 1
        }
        if (matched) {
            let beforeOk = i == 0 || !isIdentByteOf(b[i - 1])
            let afterIdx = i + w.size
            let afterOk = afterIdx >= b.size || !isIdentByteOf(b[afterIdx])
            if (beforeOk && afterOk) {
                return true
            }
        }
        i += 1
    }
    return false
}

/** 条目声明里能取到名字的关键字（按顺序匹配；越靠前越具体） */
func itemNameOf(line: String): String {
    let t = line.trimAscii()
    let prefixes = ["pub(crate) fn ", "pub fn ", "fn ", "pub const ", "const ", "pub static ",
        "static ", "pub struct ", "struct ", "pub enum ", "enum ", "pub mod ", "mod "]
    for (p in prefixes) {
        if (t.startsWith(p)) {
            var rest = t[p.size..t.size]
            // 取标识符（遇 ( : < 空格 等即停）
            var end = 0
            let b = rest.toArray()
            while (end < b.size) {
                let c = b[end]
                let isWord = (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || (c >= 48 && c <= 57) || c == 95
                if (!isWord) {
                    break
                }
                end += 1
            }
            if (end > 0) {
                // 从**字节**构造名字（标识符全是 ASCII，边界一定安全）；
                // 不写 `rest[0..end]`——那是按字节切 String，遇到多字节字符会抛 utf8 异常
                return String.fromUtf8(b[0..end])
            }
            return ""
        }
    }
    return ""
}

/**
 * 纯函数：R2-PORT-033 的判定——**定义被 ohos 门控掉、调用点还在**（只门控了一半）。
 *
 * 判据（都是确定性的）：① 某条目（`fn`/`const`/`static`/`struct`/`enum`/`mod`）的最近 cfg 排除了鸿蒙；
 * ② 同一文件里还有**没有被同样门控**的行引用了这个名字（`name(` / `name::` / `name;` / `name `）。
 */
public func halfGateGapsOf(rel: String, text: String): ArrayList<String> {
    let out = ArrayList<String>()
    let lines = text.split("\n")
    // ① 收集被排除鸿蒙的条目名 + 定义行号
    let gatedNames = ArrayList<String>()
    let gatedAt = ArrayList<Int64>()
    var i = 0
    while (i < lines.size) {
        let name = itemNameOf(lines[i])
        if (name.size > 0) {
            let cfg = nearestCfgAboveOf(lines, i, 6)
            if (cfg.size > 0 && (cfg.contains("not(target_env = \"ohos\")") ||
                cfg.contains("not(target_env=\"ohos\")"))) {
                gatedNames.add(name)
                gatedAt.add(i)
            }
        }
        i += 1
    }
    if (gatedNames.size == 0) {
        return out
    }
    // ② 找没被同样门控的引用行
    var g: Int64 = 0
    while (g < gatedNames.size) {
        let name = gatedNames[g]
        let defLine = gatedAt[g]
        var k = 0
        var refAt: Int64 = -1
        while (k < lines.size) {
            if (k != defLine) {
                let t = lines[k].trimAscii()
                if (!t.startsWith("//")) {
                    let hitRef = hasWordOf(t, name)
                    // 定义行本身（同名的别的定义）不算引用
                    if (hitRef && itemNameOf(lines[k]) != name) {
                        let cfg = nearestCfgAboveOf(lines, k, 40)
                        let gated = cfg.size > 0 && (cfg.contains("not(target_env = \"ohos\")") ||
                            cfg.contains("not(target_env=\"ohos\")"))
                        if (!gated) {
                            refAt = k
                            break
                        }
                    }
                }
            }
            k += 1
        }
        if (refAt >= 0) {
            out.add("${rel}: ${name} 的定义被 not(ohos) 门控掉（第 ${defLine + 1} 行），" +
                "但第 ${refAt + 1} 行还在引用：${lines[refAt].trimAscii()}")
        }
        g += 1
    }
    return out
}

/** 扫 `srcDir` 下所有 .rs，把两类缺口都收上来（IO 收口；判定全在纯函数里） */
func rustGateGapsUnder(srcDir: String, wantHalfGate: Bool): ArrayList<String> {
    let gaps = ArrayList<String>()
    if (!exists(Path(srcDir))) {
        return gaps
    }
    let files = ArrayList<String>()
    collectRsInto(srcDir, files, 0)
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
        if (wantHalfGate) {
            for (g in halfGateGapsOf(rel, text)) {
                gaps.add(g)
            }
        } else {
            for (g in desktopApiGateGapsOf(rel, text)) {
                gaps.add(g)
            }
        }
    }
    return gaps
}

/** 拼一段给人看的 note（前 6 条 + 总数） */
func gapsNoteOf(head: String, gaps: ArrayList<String>, fix: String): String {
    if (gaps.size == 0) {
        return ""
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
    var tail = ""
    if (gaps.size > n) {
        tail = "；…（其余 ${gaps.size - n} 处同类）"
    }
    return "${head}共 **${gaps.size} 处** —— ${shown}${tail}。处置：${fix}"
}

/**
 * 鸿蒙 tauri fork 里**整个模块/方法都不存在**的那一类（2026-12-13 cc-switch 实测）。
 *
 * 与"插件已移出依赖段、只需成对门控"不同：这些不是 `#[cfg(desktop)]` 能拆开的，
 * 而是 fork 压根没实现（托盘/菜单在鸿蒙没有对应能力）⇒ 必须**整块门控 + 同签名 no-op + 登记平台限制**。
 */
public func desktopApiMissingWholeModuleTokens(): Array<String> {
    return [
        "tauri::tray", "tauri::menu", "tray_by_id(",
        ".unminimize(", ".maximizable(", ".set_decorations(", ".set_fullscreen("
    ]
}

/** 这个特征是不是"整个模块/方法在 fork 里都没有" */
public func desktopApiMissingWholeModuleOf(token: String): Bool {
    for (t in desktopApiMissingWholeModuleTokens()) {
        if (t == token) {
            return true
        }
    }
    return false
}

/**
 * 纯函数：**按特征给处置**（这是这轮最值钱的沉淀——两类必须分开，否则 agent 会一直"补 cfg"补不动）。
 *
 * 现场：cc-switch 剩的 10 个错误全是 `tauri::tray` / `tauri::menu` / `tray_by_id` / `unminimize` /
 * `maximizable` —— agent 反复加 `#[cfg(not(target_env = "ohos"))]` 却仍在原地，因为**模块不存在**，
 * 光门控 use 不解决"整个托盘子系统在鸿蒙没有"。
 */
public func desktopApiFixHintOf(token: String): String {
    if (desktopApiMissingWholeModuleOf(token)) {
        return "鸿蒙 tauri fork 里 **`${token}` 整个模块/方法都不存在**（不是 `#[cfg(desktop)]` 能拆的）⇒ " +
            "把 `mod` / `impl` / 整段函数与调用点**一起**门控 `#[cfg(not(target_env = \"ohos\"))]`，" +
            "鸿蒙分支留**同签名 no-op**（返回 `None` / 空实现），并把该能力登记为**平台限制**" +
            "（托盘在鸿蒙没有对应物，属限制、不算 bug，A3 不计人工介入）"
    }
    return "`${token}` 属**依赖段已移出**的桌面插件：`use` 与调用点**成对**加 " +
        "`#[cfg(not(target_env = \"ohos\"))]`，鸿蒙侧留同签名降级实现（返回 `Err` 或固定沙箱路径），" +
        "保证命令仍注册、不出现 command not found"
}

/** 从一条缺口里取命中的特征词（空串=没认出） */
func gapTokenOf(gap: String): String {
    for (tk in desktopApiTokens()) {
        if (gap.contains(tk)) {
            return tk
        }
    }
    return ""
}

/**
 * 纯函数：从"没门控的调用点"里挑出**整模块缺失**那一类（托盘 / 菜单 / 窗口装饰）。
 *
 * 为什么要单独挑出来：这一类与前一类**修法完全不同**（换模块 vs 成对门控），
 * 而它被**逐条列点**时，agent 会读成"N 个地方要补 cfg"——2026-12-14 cc-switch 实测：
 * 报 36 处、真错误 10 处，agent 逐条补 cfg 跑了 174 轮仍在原地；
 * 换成"整块换 no-op 模块"后两轮编到 0。
 */
public func desktopApiWholeModuleGapsOf(gaps: ArrayList<String>): ArrayList<String> {
    let out = ArrayList<String>()
    for (g in gaps) {
        let gapToken = gapTokenOf(g)
        if (gapToken.size > 0 && desktopApiMissingWholeModuleOf(gapToken)) {
            out.add(g)
        }
    }
    return out
}

/** 纯函数：整模块缺失那一类的**一条**聚合建议（替代逐条列点；空输入回空串） */
public func desktopApiAggregateHintOf(gaps: ArrayList<String>, whole: ArrayList<String>): String {
    if (whole.size == 0) {
        return ""
    }
    let files = ArrayList<String>()
    for (g in whole) {
        let parts = g.split(":")
        if (parts.size > 0) {
            let f = parts[0]
            if (!files.contains(f)) {
                files.add(f)
            }
        }
    }
    var fileList = ""
    for (f in files) {
        if (fileList.size > 0) {
            fileList += " / "
        }
        fileList += f
    }
    return "**整模块缺失 ${whole.size} 处**（${fileList}）——这一类**别逐条补 cfg**：" +
        "把 `mod <模块>;` 换成 `#[cfg(not(target_env = \"ohos\"))] mod m;` + " +
        "`#[cfg(target_env = \"ohos\")] #[path = \"m_ohos.rs\"] mod m;` 的**同签名 no-op 模块**，" +
        "setup 里建托盘/菜单的整块与已注册命令也一起处理（no-op 命令要带 `#[tauri::command]`），" +
        "再把该能力登记为**平台限制**；照抄模板与四个坑见技能 " +
        "`references/plugin-adaptation.md`「整个模块在 fork 里没有」。" +
        "其余 ${gaps.size - whole.size} 处不属这一类，按下面的「依赖已移出」处置。"
}

public func desktopApiGateOutcome(srcDir: String): RuleOutcome {
    let o = RuleOutcome("R2-PORT-032", false, "", "", "")
    o.tier = T_GUIDE
    let gaps = rustGateGapsUnder(srcDir, false)
    if (gaps.size == 0) {
        o.note = "桌面 API 的调用点都门控过（或工程没用这些 API）——不适用"
        return o
    }
    // 按特征分类给处置：**整模块缺失**（托盘/菜单）与**依赖已移出**（dialog 等）修法完全不同，
    // 混成一句"加 cfg 门控"会害 agent 在托盘上原地打转（2026-12-13 cc-switch 实测）。
    //
    // 0.39.231：整模块那一类**不再逐条列点**，聚合成一条"换模块"建议——
    // 逐条列点会被读成"N 处要补 cfg"（2026-12-14：36 处报点、10 处真错误、174 轮仍在原地）。
    let whole = desktopApiWholeModuleGapsOf(gaps)
    var hints = ""
    for (tk in desktopApiTokens()) {
        if (desktopApiMissingWholeModuleOf(tk)) {
            continue
        }
        var n: Int64 = 0
        for (g in gaps) {
            if (g.contains(tk)) {
                n += 1
            }
        }
        if (n > 0) {
            hints += "（本类 ${n} 处）${desktopApiFixHintOf(tk)}；"
        }
    }
    var note = "鸿蒙没有这些桌面 API，但调用点没门控：共 **${gaps.size} 处**。"
    let agg = desktopApiAggregateHintOf(gaps, whole)
    if (agg.size > 0) {
        note += "\n\n① " + agg
    }
    if (hints.size > 0) {
        note += "\n\n② 依赖已移出那一类（成对门控 + 同签名降级）：" + hints
    }
    note += "\n（2026-12-13 cc-switch：这一类 22 条占当时 25 个错误的 88%；" +
        "2026-12-14 托盘那 10 条按「换模块」两轮编到 0，而逐条补 cfg 曾跑 174 轮仍在原地）"
    o.note = note
    return o
}

/**
 * R2-PORT-033 的产出：**只门控了一半**——定义被 `not(ohos)` 掉、调用点还在（只报不写）。
 */
public func halfGateOutcome(srcDir: String): RuleOutcome {
    let o = RuleOutcome("R2-PORT-033", false, "", "", "")
    o.tier = T_GUIDE
    let gaps = rustGateGapsUnder(srcDir, true)
    let note = gapsNoteOf("cfg 门控只做了一半（定义没了、调用还在）：",
        gaps,
        "把门控撤掉，或把调用点也加上同样的 `#[cfg(not(target_env = \"ohos\"))]`——" +
            "只门控定义会变成 E0425/E0433 `cannot find function …`（2026-12-13 cc-switch 三条：" +
            "`get_home_dir` / `CONFIG_LIBRARY_DIR` / `paths_from_dirs`）")
    if (note.size == 0) {
        o.note = "没有\"定义被门控、调用还在\"的形状——不适用"
        return o
    }
    o.note = note
    return o
}
