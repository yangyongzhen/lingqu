package lingqu.port

import std.collection.*
import stdx.encoding.json.*

/*
 * t2h:port —— 规则引擎与 Cargo.toml 改造（P4 第一刀：T4-1 / T4-2 / T4-6）
 *
 * 规则模型（T4-1）：每条规则 = id + 说明 + 「什么时候适用」+「怎么改」，
 * 改完给 RuleOutcome（applied / note / before / after）——四元组里的 verify/evidence
 * 在第一刀先由「幂等性」承担：改过的文件再跑一遍，所有规则 applied=false。
 *
 * 文本变换纪律（T4-2）：**只在行级做字面量操作，不引 regex、不重排既有行**——
 * 保注释、保顺序，改完的文件人要能直接读。判定"已改过"看目标状态（钉没钉、
 * 有没有该段），不依赖标记；追加块额外带 `# === lingqu: <rule-id> ===` 标记，
 * 让人工一眼看出哪些行是工具写的（T4-6 幂等的第一半；t2h:revert 是另一半）。
 *
 * 规则库来源（与 deps 包同源，全部实测）：
 *   habit-tree @ ohos 分支 `git diff main..ohos -- src-tauri/Cargo.toml`——
 *   6 条规则逐条对应迁移前后的 6 处改动。
 */

// ===== fork / 版本常量（与 deps 包 R2-DEPS-* 同源同值，改动要两边同步）=====
public let OHOS_TAURI_REV = "e3bf6eb168bacc7bb5c8c32d923bb8beaf77c92b"
public let OHOS_WRY_REV = "6aaf4b84b6e420015c6a14f264f1c7399f150392"
public let OHOS_TAO_REV = "813572fbe582005e2fb513458bc212842745ceab"
public let OHOS_ABILITY_REV = "295a276a699ba2352addc69b8cacb6acd3be6ab1"
public const OHOS_TAURI_URL = "https://github.com/yangyongzhen/tauri"
public let OHOS_WRY_URL = "https://github.com/tauri-apps/wry"
public let OHOS_TAO_URL = "https://github.com/tauri-apps/tao"
public let OHOS_ABILITY_URL = "https://github.com/yangyongzhen/openharmony-ability"
public let OHOS_ABILITY_UPSTREAM = "https://github.com/harmony-contrib/openharmony-ability.git"

/** 动作三档（T4-8）：auto=规则机械完成；guide=给方案留人工（计数进 A3 口径） */
public let T_AUTO = "auto"
public let T_GUIDE = "guide"

/** 规则执行结果（evidence 载体：before/after 给 UI 与报告直接展示） */
public class RuleOutcome {
    public var id: String
    public var applied: Bool
    public var note: String
    public var before: String
    public var after: String
    public var tier: String
    /**
     * 这一条是否**需要人拍一次板**（A3 人工介入的计数口径）。
     *
     * 与 `applied` 的分工（0.13.1 明确，此前混着用导致 A3 少算）：
     *   applied    = 规则是否已经动手（文件改过了 / 模板已生成）
     *   needsHuman = 这一条必须人来确认（guide 档：SDK 路径待填、confirm 调用点待改…）
     * 二者可以同时为真（012/013 探测到调用点并给了方案 = 已产出 + 待人改），
     * 也可以 applied=false + needsHuman=true（008 未设 NATIVE_OHOS_SDK：不写坏文件，但必须人来填）。
     */
    public var needsHuman: Bool = false

    public init(id: String, applied: Bool, note: String, before: String, after: String) {
        this.id = id
        this.applied = applied
        this.note = note
        this.before = before
        this.after = after
        this.tier = T_AUTO
    }

    public func toJson(): JsonObject {
        var o = JsonObject()
        o.put("id", JsonString(this.id))
        o.put("applied", JsonBool(this.applied))
        o.put("note", JsonString(this.note))
        o.put("before", JsonString(this.before))
        o.put("after", JsonString(this.after))
        o.put("tier", JsonString(this.tier))
        o.put("needsHuman", JsonBool(this.needsHuman))
        return o
    }
}

/** 一轮规则执行的汇总（afterText 是改完的全文；dryRun 时不落盘） */
public class PortResult {
    public var outcomes: ArrayList<RuleOutcome> = ArrayList<RuleOutcome>()
    public var afterText: String = ""

    public func appliedCount(): Int64 {
        var n: Int64 = 0
        for (o in this.outcomes) {
            if (o.applied) {
                n += 1
            }
        }
        return n
    }

    /** T4-8 人工介入口径：本轮回合里**需要人拍板**的条数（guide 档 → A3 计数） */
    public func humanCount(): Int64 {
        var n: Int64 = 0
        for (o in this.outcomes) {
            if (o.needsHuman) {
                n += 1
            }
        }
        return n
    }

    /** auto 档：规则机械完成的条数 */
    public func autoCount(): Int64 {
        var n: Int64 = 0
        for (o in this.outcomes) {
            if (o.tier != T_GUIDE && o.applied) {
                n += 1
            }
        }
        return n
    }

    public func outcomesJson(): JsonArray {
        var arr = JsonArray()
        for (o in this.outcomes) {
            arr.add(o.toJson())
        }
        return arr
    }

    public func countersJson(): JsonObject {
        var o = JsonObject()
        o.put("auto", JsonInt(this.autoCount()))
        o.put("guide", JsonInt(this.humanCount()))
        return o
    }}

// ===== 行级工具（不引 regex 的字面量操作）=====

public func indexOfOr(text: String, ch: String): Int64 {
    match (text.indexOf(ch)) {
        case Some(i) => return i
        case None => return -1
    }
}

/** 行首空白（本库没有 trimStartAscii——手数字符；TOML 行缩进只有空格/制表） */
public func leadingIndentOf(line: String): String {
    var n: Int64 = 0
    let bytes = line.toArray()
    for (b in bytes) {
        if (b == 32 || b == 9) {
            n += 1
        } else {
            break
        }
    }
    if (n == 0) {
        return ""
    }
    return line[0..n]
}

/** 取 `key = { ... }` 或 `key = "..."` 行的 key；非赋值行返回 "" */
public func keyOf(line: String): String {
    let eq = indexOfOr(line, "=")
    if (eq <= 0) {
        return ""
    }
    return line[0..eq].trimAscii()
}

/** 取行内 `features = [` ... `]` 的内容（不含括号）；没有返回 "" */
public func featuresInnerOf(line: String): String {
    let marker = "features"
    let fi = indexOfOr(line, marker)
    if (fi < 0) {
        return ""
    }
    let bo = indexOfOr(line[fi..], "[")
    if (bo < 0) {
        return ""
    }
    let openAbs = fi + bo
    let rest = line[(openAbs + 1)..]
    let bc = indexOfOr(rest, "]")
    if (bc < 0) {
        return ""
    }
    return rest[0..bc]
}

/**
 * 段定位：返回 header 行下标；没有返回 -1。
 *
 * 必须**精确匹配表头**（允许后跟空白或 # 注释）：前缀匹配会让 `[patch.crates-io]`
 * 命中 `[patch.crates-io.serde]` 子表，把 fork 条目插进子表破坏 Cargo.toml（#32）。
 */
func sectionIndex(lines: ArrayList<String>, headerPrefix: String): Int64 {
    for (i in 0..lines.size) {
        let l = lines[i].trimAscii()
        if (l == headerPrefix) {
            return i
        }
        if (l.startsWith(headerPrefix)) {
            let rest = l[headerPrefix.size..].trimAscii()
            if (rest == "" || rest.startsWith("#")) {
                return i
            }
        }
    }
    return -1
}

/** 段结束行（下一个段头）下标；段到文件尾返回 lines.size */
func sectionEnd(lines: ArrayList<String>, headerIdx: Int64): Int64 {
    var i = headerIdx + 1
    while (i < lines.size) {
        if (lines[i].trimAscii().startsWith("[")) {
            return i
        }
        i += 1
    }
    return lines.size
}

// ===== 六条 Cargo.toml 规则（对应 habit-tree main→ohos 的六处 diff）=====

/**
 * R2-PORT-001：[lib] crate-type 补 cdylib（OHOS 产出 .so 必需）。
 * 已有 crate-type 且含 cdylib → 跳过；有 crate-type 不含 → 原地补；
 * 没有 crate-type 行 → 在 [lib] 下插入。
 */
func ruleCdylib(lines: ArrayList<String>, out: RuleOutcome): ArrayList<String> {
    let libIdx = sectionIndex(lines, "[lib]")
    if (libIdx < 0) {
        out.note = "无 [lib] 段（单 bin 工程？）——跳过"
        return lines
    }
    let end = sectionEnd(lines, libIdx)
    var i = libIdx + 1
    while (i < end) {
        if (keyOf(lines[i]) == "crate-type") {
            if (lines[i].contains("cdylib")) {
                out.note = "crate-type 已含 cdylib——跳过"
                return lines
            }
            // crate-type 行形如 crate-type = ["a", "b"]——规范化为桌面+OHOS 双用形态
            // （与 habit-tree 真实 diff 一致：["rlib"] → ["staticlib", "cdylib", "rlib"]）
            let bo = indexOfOr(lines[i], "[")
            if (bo < 0) {
                out.note = "crate-type 行格式不认识——跳过（留人工）"
                return lines
            }
            let newline = lines[i][0..bo] + "[\"staticlib\", \"cdylib\", \"rlib\"]"
            out.applied = true
            out.before = lines[i]
            out.after = newline
            out.note = "crate-type 原地补 cdylib"
            lines[i] = newline
            return lines
        }
        i += 1
    }
    // 段里没有 crate-type 行：在 [lib] 头后插入
    let block = ["# === lingqu: R2-PORT-001 ===", "crate-type = [\"staticlib\", \"cdylib\", \"rlib\"]"]
    out.applied = true
    out.before = ""
    out.after = joinLines(block)
    out.note = "[lib] 段缺 crate-type，插入桌面+OHOS 双用形态"
    return insertLines(lines, libIdx + 1, block)
}

/**
 * R2-PORT-002 的补充（0.39.207）：同一个 crate 可能在**两处**声明——
 * `[dependencies] tauri = { version = "=2.11.6", … }` 与
 * `[target.'cfg(…).dependencies.tauri] version = "=2.11.6"`。
 * 只改前者，cargo 立刻报 `failed to select a version for tauri`：
 * 「required `=2.11.6` … previously selected `tauri v2.11.5`」（note-gen 2026-12-07 实测）。
 *
 * 判据：所有 `[…dependencies.tauri]` 表里的 version 行统一钉到 =2.11.5；
 * 表头之外的行不动（主依赖行由 `ruleTauriPin` 主体处理）。
 */
public func fixTauriTablesVersionOf(lines: ArrayList<String>, out: RuleOutcome): ArrayList<String> {
    let res = ArrayList<String>()
    var inTauriTable = false
    var changed: Int64 = 0
    for (raw in lines) {
        let t = raw.trimAscii()
        if (t.startsWith("[")) {
            inTauriTable = t.endsWith(".dependencies.tauri]")
            res.add(raw)
            continue
        }
        if (inTauriTable && t.startsWith("version") && t.contains("\"=") && !t.contains("\"=2.11.5\"")) {
            res.add("${leadingIndentOf(raw)}version = \"=2.11.5\"")
            changed += 1
            continue
        }
        res.add(raw)
    }
    if (changed > 0) {
        out.applied = true
        if (out.note.size > 0) {
            out.note += "；"
        }
        out.note += "目标专属 tauri 依赖表版本同步为 =2.11.5（${changed} 处）"
    }
    return res
}

/**
 * R2-PORT-002：tauri 版本钉 =2.11.5 + features 补 custom-protocol / protocol-asset。
 * 只认 [dependencies] 段里 `tauri = ` 开头的行；features 原样保留并合并。
 *
 * 0.13.1 修（原实现会把工程改坏/改跑偏的两处）：
 *   ① 以前一律重写成 `{ version = "=2.11.5", features = [...] }`，顺带**丢掉**
 *      原有的 default-features / optional / 其它键——那是静默改行为；
 *      现在把不认识的键原样搬过去。
 *   ② 多行 features（`features = [\n "a",\n "b"\n]`）以前只匹配到本行、拿不到 `]`，
 *      会把用户 features 全部丢掉但留下续行 → **Cargo.toml 直接语法错误**。
 *      现在识别为多行形态，如实跳过并转 guide（不猜、不破坏）。
 */
func ruleTauriPin(lines: ArrayList<String>, out: RuleOutcome): ArrayList<String> {
    // 先统一所有 tauri 依赖表的 version（两处声明会打架，见 fixTauriTablesVersionOf）
    let pinned = fixTauriTablesVersionOf(lines, out)
    let depIdx = sectionIndex(pinned, "[dependencies]")
    if (depIdx < 0) {
        out.note = "无 [dependencies] 段——跳过"
        return pinned
    }
    let end = sectionEnd(pinned, depIdx)
    var i = depIdx + 1
    while (i < end) {
        let t = pinned[i].trimAscii()
        if (t.startsWith("tauri ") || t.startsWith("tauri =")) {
            if (t.contains("\"=2.11.5\"")) {
                out.note = "tauri 已钉 =2.11.5——跳过"
                return pinned
            }
            // 多行 features：本行有 `[` 但没有 `]` → 不碰（机械改会留下续行变语法错误）
            let openBr = indexOfOr(t, "[")
            if (openBr >= 0 && indexOfOr(t[openBr..], "]") < 0) {
                out.tier = T_GUIDE
                out.note = "tauri 的 features 是多行数组——机械合并会改坏结构，留人工（模板见 after）"
                out.after = "tauri = { version = \"=2.11.5\", features = [原有 features… , \"custom-protocol\", \"protocol-asset\"] }"
                return pinned
            }
            // 拆 features
            var feats = ""
            if (indexOfOr(t, "features") >= 0) {
                feats = featuresInnerOf(t)
            }
            // 合并必需 features（已有就不重复）
            var merged = ArrayList<String>()
            if (feats.trimAscii() != "") {
                for (seg in feats.split(",", -1)) {
                    let s = seg.trimAscii().replace("\"", "")
                    if (s != "" && !merged.contains(s)) {
                        merged.add(s)
                    }
                }
            }
            if (!merged.contains("custom-protocol")) {
                merged.add("custom-protocol")
            }
            if (!merged.contains("protocol-asset")) {
                merged.add("protocol-asset")
            }
            var farr = ArrayList<String>()
            for (f in merged) {
                farr.add("\"${f}\"")
            }
            var joined = ""
            for (j in 0..farr.size) {
                if (j > 0) {
                    joined += ", "
                }
                joined += farr[j]
            }
            // 保留原行里除 version / features 之外的键（default-features、optional、target…）
            let extra = otherKeysOf(t, ["version", "features"])
            let indent = leadingIndentOf(pinned[i])
            var newline = "${indent}tauri = { version = \"=2.11.5\", features = [${joined}]"
            if (extra != "") {
                newline += ", ${extra}"
            }
            newline += " }"
            out.applied = true
            out.before = pinned[i]
            out.after = "${indent}# 版本钉 =2.11.5：patch 按精确版本替换（^2.11 会绕过 patch，见 lingqu R2-PORT-002）\n${newline}"
            out.note = "tauri 钉 =2.11.5 + features 合并 custom-protocol/protocol-asset"
            // 行模型纪律：注释与代码各占一行元素，绝不往单个元素里塞 \n
            // （否则后续规则按行扫 "tauri" 时命中的是注释行，误判成非 Tauri 工程）
            return spliceLines(pinned, i, 1, [
                "${indent}# 版本钉 =2.11.5：patch 按精确版本替换（^2.11 会绕过 patch，见 lingqu R2-PORT-002）",
                newline
            ])
        }
        i += 1
    }
    out.note = "[dependencies] 里没有 tauri——跳过（非 Tauri 工程？）"
    return pinned
}

/**
 * 取 `{ a = 1, b = "x", c = [...] }` 里除 excludedKeys 之外的键值对原文（用 ", " 连接）。
 * 用于「保留用户原有配置」——不认识的键原样搬走，比丢掉强（丢掉是静默改行为）。
 * 只做一层花括号内的逗号切分；嵌套 `{}`/`[]` 内部不切（够本项目用，且不引入 regex）。
 */
public func otherKeysOf(line: String, excludedKeys: Array<String>): String {
    let openBr = indexOfOr(line, "{")
    if (openBr < 0) {
        return ""
    }
    let closeBr = indexOfOr(line[openBr..], "}")
    if (closeBr < 0) {
        return ""
    }
    let inner = line[(openBr + 1)..(openBr + closeBr)]
    // 按顶层逗号切（跳过 [] 与 {} 内部）；按字节走（本库 String 下标返回字节，见 leadingIndentOf）
    let bytes = inner.toArray()
    let segs = ArrayList<String>()
    var depth: Int64 = 0
    var start: Int64 = 0
    var i: Int64 = 0
    while (i < bytes.size) {
        let ch = bytes[i]
        if (ch == 91 || ch == 123) {
            depth += 1
        } else if (ch == 93 || ch == 125) {
            depth -= 1
        } else if (ch == 44 && depth == 0) {
            segs.add(inner[start..i])
            start = i + 1
        }
        i += 1
    }
    segs.add(inner[start..])
    var kept = ArrayList<String>()
    for (seg in segs) {
        let s = seg.trimAscii()
        if (s == "") {
            continue
        }
        let eq = indexOfOr(s, "=")
        if (eq <= 0) {
            continue
        }
        let k = s[0..eq].trimAscii()
        var isExcluded = false
        for (e in excludedKeys) {
            if (k == e) {
                isExcluded = true
                break
            }
        }
        if (!isExcluded) {
            kept.add(s)
        }
    }
    var joined = ""
    for (j in 0..kept.size) {
        if (j > 0) {
            joined += ", "
        }
        joined += kept[j]
    }
    return joined
}

/**
 * R2-PORT-003：tauri-build 版本钉 =2.6.3（[build-dependencies] 段）。
 */
func ruleTauriBuildPin(lines: ArrayList<String>, out: RuleOutcome): ArrayList<String> {
    let idx = sectionIndex(lines, "[build-dependencies]")
    if (idx < 0) {
        out.note = "无 [build-dependencies] 段——跳过"
        return lines
    }
    let end = sectionEnd(lines, idx)
    var i = idx + 1
    while (i < end) {
        let t = lines[i].trimAscii()
        // 键名必须恰好是 tauri-build（后跟空白或 `=`），不能误匹配 tauri-build-helper（#34）
        if (isDepKeyLineOf(t, "tauri-build")) {
            if (t.contains("\"=2.6.3\"")) {
                out.note = "tauri-build 已钉 =2.6.3——跳过"
                return lines
            }
            // 内联表里必须定位 `version` 键后再替换：features/package 排在前面时不能改错引号串（#34）
            let open = if (t.contains("{")) {
                versionOpenQuoteOf(t)
            } else {
                nextQuoteFrom(t, 0)
            }
            if (open < 0) {
                out.note = "tauri-build 行格式不认识（找不到 version 字段）——跳过（留人工）"
                return lines
            }
            let closeRel = indexOfOr(t[(open + 1)..], "\"")
            if (closeRel < 0) {
                out.note = "tauri-build 行格式不认识——跳过（留人工）"
                return lines
            }
            let closeIdx = open + 1 + closeRel
            let newline = t[0..(open + 1)] + "=2.6.3" + t[closeIdx..]
            out.applied = true
            out.before = lines[i]
            out.after = newline
            out.note = "tauri-build 钉 =2.6.3"
            lines[i] = newline
            return lines
        }
        i += 1
    }
    out.note = "[build-dependencies] 里没有 tauri-build——跳过"
    return lines
}

/** 这一行是否是名为 `name` 的依赖键（`name =` / `name=` / `name` 后跟空白；排除 `name-xxx`） */
func isDepKeyLineOf(t: String, name: String): Bool {
    if (!t.startsWith(name) || t.size <= name.size) {
        return false
    }
    let b = t[name.size]
    return b == 32u8 || b == 9u8 || b == 61u8
}

/** 从 `from` 起找第一个 `"`（返回下标；没有给 -1） */
func nextQuoteFrom(t: String, from: Int64): Int64 {
    let bytes = t.toArray()
    var i = from
    while (i < Int64(bytes.size)) {
        if (bytes[i] == 34u8) {
            return i
        }
        i += 1
    }
    return -1
}

/** 内联表里 `version = "..."` 的开引号下标（没有 version 字段给 -1） */
func versionOpenQuoteOf(t: String): Int64 {
    match (t.indexOf("version")) {
        case Some(vp) =>
            let bytes = t.toArray()
            var i = vp + 7
            while (i < Int64(bytes.size) && (bytes[i] == 32u8 || bytes[i] == 9u8)) {
                i += 1
            }
            if (i >= Int64(bytes.size) || bytes[i] != 61u8) {
                return -1
            }
            i += 1
            while (i < Int64(bytes.size) && (bytes[i] == 32u8 || bytes[i] == 9u8)) {
                i += 1
            }
            if (i < Int64(bytes.size) && bytes[i] == 34u8) {
                return i
            }
            return -1
        case None => return -1
    }
}

/**
 * R2-PORT-004：wry 钉 =0.56.0 + default-features = false（防 registry 高版本绕过 patch）。
 * 有 wry 行 → 规范化改写；没有 → 在 [dependencies] 段尾追加。
 */
func ruleWryPin(lines: ArrayList<String>, out: RuleOutcome): ArrayList<String> {
    let canonical = "wry = { version = \"=0.56.0\", default-features = false }"
    let depIdx = sectionIndex(lines, "[dependencies]")
    if (depIdx < 0) {
        out.note = "无 [dependencies] 段——跳过"
        return lines
    }
    // 非 Tauri 工程不追加 wry（wry 钉版只在 tauri 存在时有意义）
    var hasTauri = false
    let depEnd = sectionEnd(lines, depIdx)
    var di = depIdx + 1
    while (di < depEnd) {
        let dt = lines[di].trimAscii()
        if (dt.startsWith("tauri ") || dt.startsWith("tauri =")) {
            hasTauri = true
            break
        }
        di += 1
    }
    if (!hasTauri) {
        out.note = "无 tauri 依赖（非 Tauri 工程）——跳过"
        return lines
    }
    let end = sectionEnd(lines, depIdx)
    var i = depIdx + 1
    while (i < end) {
        let t = lines[i].trimAscii()
        if (t.startsWith("wry ") || t.startsWith("wry =")) {
            if (t.contains("\"=0.56.0\"") && t.contains("default-features = false")) {
                out.note = "wry 已钉 =0.56.0 且 default-features=false——跳过"
                return lines
            }
            out.applied = true
            out.before = lines[i]
            out.after = canonical
            out.note = "wry 钉 =0.56.0 + default-features=false（防 ^ 绕过 patch）"
            lines[i] = canonical
            return lines
        }
        i += 1
    }
    out.applied = true
    out.before = ""
    out.after = "# === lingqu: R2-PORT-004 ===\n${canonical}"
    out.note = "[dependencies] 无 wry，追加钉版行"
    return insertLines(lines, end, ["# === lingqu: R2-PORT-004 ===", canonical])
}

/**
 * R2-PORT-005：追加 [target.'cfg(target_env = "ohos")'.dependencies] 段
 * （napi 桥接：mobile_entry_point 宏展开必需）。
 */
func ruleOhosTargetDeps(lines: ArrayList<String>, out: RuleOutcome): ArrayList<String> {
    for (i in 0..lines.size) {
        if (lines[i].contains("target_env") && lines[i].contains("ohos") && lines[i].trimAscii().startsWith("[target")) {
            out.note = "已有 OHOS target 段——跳过"
            return lines
        }
    }
    let block = [
        "# === lingqu: R2-PORT-005 ===",
        "# OHOS：napi 桥接（mobile_entry_point 宏展开必需，缺了报 cannot find crate napi_ohos）",
        "[target.'cfg(target_env = \"ohos\")'.dependencies]",
        "napi-derive-ohos = \"1.1\"",
        "napi-ohos = { version = \"1.1\", features = [\"napi8\"] }",
        "openharmony-ability = { git = \"${OHOS_ABILITY_URL}\", rev = \"${OHOS_ABILITY_REV}\" }"
    ]
    // 插到 [profile 段之前（保持 profile 在文件尾的习惯），否则追加到文件尾
    var at = lines.size
    for (i in 0..lines.size) {
        if (lines[i].trimAscii().startsWith("[profile")) {
            at = i
            break
        }
    }
    out.applied = true
    out.before = ""
    out.after = joinLines(block)
    out.note = "追加 OHOS target 段（napi 桥接 + ArkTS 桥）"
    return insertLines(lines, at, block)
}

/**
 * OHOS fork 替换条目（tauri 家族 + wry + tao）。
 *
 * **刻意不含 `tauri-utils`**（0.39.207，note-gen 实测）：fork 的 `tauri` 自己就声明
 * `tauri-utils` 走 git（解析出 2.9.3），而 crates.io 上较新的插件（如 `tauri-plugin-autostart 2.4.0`
 * → `tauri-plugin 2.8.0`）要求 `tauri-utils ~2.11.0`。用 `[patch]` 把它统一到 fork ⇒
 * 插件版本需求无解（`failed to select a version for tauri-utils … versions that meet ~2.11.0 are: 2.11.0`）；
 * 放开 patch 后两个版本并存（fork 用它自己的 2.9.3，插件用 crates.io 2.11.0），解析与编译都通。
 */
func tauriForkEntries(): Array<String> {
    return [
        "tauri = { git = \"${OHOS_TAURI_URL}\", rev = \"${OHOS_TAURI_REV}\" }",
        "tauri-build = { git = \"${OHOS_TAURI_URL}\", rev = \"${OHOS_TAURI_REV}\" }",
        "tauri-macros = { git = \"${OHOS_TAURI_URL}\", rev = \"${OHOS_TAURI_REV}\" }",
        "tauri-codegen = { git = \"${OHOS_TAURI_URL}\", rev = \"${OHOS_TAURI_REV}\" }",
        "tauri-runtime = { git = \"${OHOS_TAURI_URL}\", rev = \"${OHOS_TAURI_REV}\" }",
        "tauri-runtime-wry = { git = \"${OHOS_TAURI_URL}\", rev = \"${OHOS_TAURI_REV}\" }",
        "wry = { git = \"${OHOS_WRY_URL}\", rev = \"${OHOS_WRY_REV}\" }",
        "tao = { git = \"${OHOS_TAO_URL}\", rev = \"${OHOS_TAO_REV}\" }"
    ]
}

/** 从依赖行取 crate 名（`tauri-build = { … }` → `tauri-build`）；纯函数，可单测 */
public func crateNameOfDepLineOf(line: String): String {
    let t = line.trimAscii()
    var i: Int64 = 0
    while (i < t.size) {
        let c = t[i]
        if (c == 32 || c == 61) { // 空格 / '='
            break
        }
        i += 1
    }
    return t[0..i]
}

/**
 * 段 `[from, to)` 里是否定义了某个 crate（**整名**匹配：`tauri` 不匹配 `tauri-build`）。
 * 纯函数，可单测——它是"patch 到底换没换"的判据核心。
 */
public func sectionDefinesCrateOf(lines: ArrayList<String>, from: Int64, to: Int64, name: String): Bool {
    var i = from
    while (i < to) {
        let t = lines[i].trimAscii()
        if (t.startsWith(name + " ") || t.startsWith(name + "=") || t.startsWith(name + ".")) {
            return true
        }
        i += 1
    }
    return false
}

/**
 * R2-PORT-006：追加/补齐 [patch.crates-io] 与 [patch."harmony-contrib..."] 段
 * （fork 替换：用 git URL + rev 固定，clone 即用、可复现）。
 *
 * 0.39.207 修（note-gen 实测）：旧判据「有 `[patch` 段就跳过」只查**存在**不查**内容**——
 * 该工程的 patch 段只换了 clipboard（path 依赖），tauri 仍是 crates.io 版 ⇒ 官方 tauri 在
 * `cfg(target_os = "linux")` 段拉 gtk / tray-icon ⇒ `glib-sys` build script 直接失败，
 * 交叉编译连跑三次都停在同一条。现在**逐条**核对 9 个 fork 条目与 ability 段，缺哪条补哪条。
 */
func rulePatchSection(lines: ArrayList<String>, out: RuleOutcome): ArrayList<String> {
    var result = lines
    let fork = tauriForkEntries()
    let cratesIdx = sectionIndex(result, "[patch.crates-io]")
    if (cratesIdx >= 0) {
        let end = sectionEnd(result, cratesIdx)
        let missing = ArrayList<String>()
        for (e in fork) {
            if (!sectionDefinesCrateOf(result, cratesIdx + 1, end, crateNameOfDepLineOf(e))) {
                missing.add(e)
            }
        }
        if (missing.size > 0) {
            var block = ArrayList<String>()
            block.add("# === lingqu: R2-PORT-006（补 OHOS fork 替换）===")
            for (m in missing) {
                block.add(m)
            }
            result = insertLines(result, cratesIdx + 1, block.toArray())
            out.applied = true
            out.after = joinLines(block.toArray())
            out.note = "[patch.crates-io] 缺 ${missing.size} 条 OHOS fork 替换，已补（原有 patch 保留）"
        } else {
            out.note = "[patch.crates-io] 已含 tauri/wry/tao 的 OHOS fork——跳过"
        }
    } else {
        var block = ArrayList<String>()
        block.add("# === lingqu: R2-PORT-006 ===")
        block.add("# ---- OHOS fork 替换（yangyongzhen/tauri feat/open-harmony）----")
        block.add("# 用 [patch] 而非 path 依赖：避免 links=\"Tauri\" 冲突；rev 固定保证可复现。")
        block.add("# wry/tao 必须一并 patch（fork 的 workspace patch 不跨工程继承）。")
        block.add("[patch.crates-io]")
        for (e in fork) {
            block.add(e)
        }
        out.applied = true
        out.after = joinLines(block.toArray())
        out.note = "追加 [patch.crates-io]（fork 替换）"
        if (result.size > 0 && result[result.size - 1].trimAscii() != "") {
            result.add("")
        }
        for (l in block) {
            result.add(l)
        }
    }

    // ability 段是另一张表（表头带上游 URL），同样按"存在与否"补
    let abilityHeader = "[patch.\"${OHOS_ABILITY_UPSTREAM}\"]"
    if (sectionIndex(result, abilityHeader) < 0) {
        var ab = ArrayList<String>()
        ab.add("")
        ab.add("# openharmony-ability main 已重构（webview 拆为独立 crate），")
        ab.add("# wry/tauri 的 OHOS 分支仍要求 0.3.0 webview feature → patch 到 ${OHOS_ABILITY_REV}")
        ab.add(abilityHeader)
        ab.add("openharmony-ability = { git = \"${OHOS_ABILITY_URL}\", rev = \"${OHOS_ABILITY_REV}\" }")
        ab.add("openharmony-ability-derive = { git = \"${OHOS_ABILITY_URL}\", rev = \"${OHOS_ABILITY_REV}\" }")
        for (l in ab) {
            result.add(l)
        }
        out.applied = true
        if (out.note.size > 0) {
            out.note += "；"
        }
        out.note += "补 openharmony-ability patch 段"
    }
    return result
}

func joinLines(block: Array<String>): String {
    var s = ""
    for (i in 0..block.size) {
        if (i > 0) {
            s += "\n"
        }
        s += block[i]
    }
    return s
}

/**
 * 在下标 at 处插入多行（本库 ArrayList 没有 insert，只有 add 追加——
 * 用重建实现；行数量级是 Cargo.toml 几十行，重建无性能顾虑）。
 */
func insertLines(lines: ArrayList<String>, at: Int64, block: Array<String>): ArrayList<String> {
    return spliceLines(lines, at, 0, block)
}

/** 把 at 起 count 行替换为 block（行模型纪律：一行一个元素，绝不往元素里塞 \n） */
func spliceLines(lines: ArrayList<String>, at: Int64, count: Int64, block: Array<String>): ArrayList<String> {
    let out = ArrayList<String>()
    var inserted = false
    var i: Int64 = 0
    while (i < lines.size) {
        if (i == at && !inserted) {
            for (l in block) {
                out.add(l)
            }
            inserted = true
            i += count
            continue
        }
        out.add(lines[i])
        i += 1
    }
    if (!inserted) {
        for (l in block) {
            out.add(l)
        }
    }
    return out
}

// ===== R2-PORT-016：reqwest 的 TLS 栈（0.39.99）=====
//
// 现象（note-gen-2 实测，2026-11-08）：
//   cargo build --release --target aarch64-unknown-linux-ohos 报
//     Could not find directory of OpenSSL installation
//     pkg-config has not been configured to support cross-compilation
//   紧随其后的 custom build command 是 openssl-sys。
// 根因：`reqwest` 的**默认特性**含 `default-tls`（← native-tls ← openssl-sys），
//   OHOS 上没有 OpenSSL 可链接。工程里写了 `features = [… "rustls-tls" …]`
//   但**没关** `default-features` ⇒ rustls 与 native-tls 同时进依赖树，后者必失败。
// 处置：`default-features = false` + 把原默认集合里与 TLS 无关的纯 Rust 项补回来
//   （`charset` / `http2`，0.12 起还有 `system-proxy`），这样行为只差 TLS 后端，
//   不是"顺手砍掉几个特性"。
//
// 为什么必须是**规则**而不是只在技能里写一句：技能只在 agent 去读时才起作用，
//   而日志症状串（OpenSSL / pkg-config）与"reqwest 默认特性"之间没有字面联系，
//   agent 会顺着"装 OpenSSL / 配 pkg-config"这条死路把整轮预算烧掉（§4-130 同族）。
//   规则在这里是**确定性**的：重跑 `t2h:port` 自己就把它改好了。

/** 取 `a.b[.c]` 版本串的第 idx 段（"0.12.22" 的 1 → 12）；解析不出返回 -1 */
func versionSegmentOf(ver: String, idx: Int64): Int64 {
    let parts = ver.split(".", -1)
    if (idx >= parts.size) {
        return -1
    }
    let seg = parts[idx]
    var n: Int64 = 0
    var sawDigit = false
    for (b in seg.toArray()) {
        if (b < 48 || b > 57) {
            break
        }
        n = n * 10 + Int64(b) - 48
        sawDigit = true
    }
    if (!sawDigit) {
        return -1
    }
    return n
}

/** reqwest 版本主号（"0.12" → 0；解析不出 → -1） */
public func reqwestMajorOf(ver: String): Int64 {
    return versionSegmentOf(ver, 0)
}

/** reqwest 版本次号（"0.12.22" → 12；解析不出 → -1） */
public func reqwestMinorOf(ver: String): Int64 {
    return versionSegmentOf(ver, 1)
}

/**
 * 关掉 `default-tls` 之后**必须补回**的纯 Rust 默认特性（保持行为只差 TLS 后端）。
 * 0.11+ 的默认集合是 `["default-tls", "charset", "http2"]`，0.12 起加了 `system-proxy`；
 * 0.10 及更早集合不同 ⇒ 返回空表，由调用方降 guide（不猜）。
 */
public func preservedDefaultFeatures(ver: String): ArrayList<String> {
    let out = ArrayList<String>()
    let major = reqwestMajorOf(ver)
    let minor = reqwestMinorOf(ver)
    if (major < 0 || minor < 0) {
        return out
    }
    if (major == 0 && minor < 11) {
        return out
    }
    out.add("charset")
    out.add("http2")
    if (major >= 1 || minor >= 12) {
        out.add("system-proxy")
    }
    return out
}

/** 从依赖行里取版本串：`reqwest = "0.12"` 与 `reqwest = { version = "0.12", … }` 都认 */
public func depVersionOf(line: String): String {
    var from: Int64 = 0
    let vi = indexOfOr(line, "version")
    if (vi >= 0) {
        from = vi
    }
    let head = line[from..]
    let q1 = indexOfOr(head, "\"")
    if (q1 < 0) {
        return ""
    }
    let rest = head[(q1 + 1)..]
    let q2 = indexOfOr(rest, "\"")
    if (q2 < 0) {
        return ""
    }
    return rest[0..q2]
}

/** 行尾 `# …` 注释（引号之外第一个 `#` 起，含 `#`）；没有返回 "" */
public func trailingCommentOf(line: String): String {
    let bytes = line.toArray()
    var inQuote = false
    var i: Int64 = 0
    while (i < Int64(bytes.size)) {
        let b = bytes[i]
        if (b == 34) {
            inQuote = !inQuote
        } else if (b == 35 && !inQuote) {
            return line[i..]
        }
        i += 1
    }
    return ""
}

/**
 * R2-PORT-016：reqwest 关掉默认特性（default-tls 会拉 openssl-sys）+ 补 rustls-tls。
 *
 * 边界（都按"不猜、不静默改语义"）：
 *   - 已 `default-features = false` 且带 `rustls-tls` → 幂等跳过；
 *   - 显式要了 `native-tls` / `default-tls` / `default-features = true` → guide（换后端是语义变更）；
 *   - features 多行数组 → guide（机械合并会留下续行，改坏文件；同 R2-PORT-002 的教训）；
 *   - 版本 < 0.11 或取不到 version（git/path 依赖）→ guide（默认特性集合未知）；
 *   - reqwest 只在 `[target.*]` / dev 段出现 → guide（不猜该改哪一段）。
 */
func ruleReqwestRustls(lines: ArrayList<String>, out: RuleOutcome): ArrayList<String> {
    let depIdx = sectionIndex(lines, "[dependencies]")
    if (depIdx < 0) {
        out.note = "无 [dependencies] 段——跳过"
        return lines
    }
    let end = sectionEnd(lines, depIdx)
    var found: Int64 = -1
    var i = depIdx + 1
    while (i < end) {
        let t = lines[i].trimAscii()
        if (t.startsWith("reqwest =") || t.startsWith("reqwest=")) {
            found = i
            break
        }
        i += 1
    }
    if (found < 0) {
        var elsewhere = false
        for (j in 0..lines.size) {
            let t = lines[j].trimAscii()
            if (t.startsWith("reqwest =") || t.startsWith("reqwest=")) {
                elsewhere = true
                break
            }
        }
        if (elsewhere) {
            out.tier = T_GUIDE
            out.note = "reqwest 不在 [dependencies] 段（target / dev-dependencies？）——不机械改，留人工"
            out.after = "reqwest = { version = \"0.12\", default-features = false, features = [\"rustls-tls\", \"charset\", \"http2\", \"system-proxy\"] }"
            return lines
        }
        out.note = "[dependencies] 里没有 reqwest——跳过（不用 HTTP 栈）"
        return lines
    }

    let raw = lines[found]
    let t = raw.trimAscii()
    // 多行 features：本行有 `[` 但没有 `]` → 不碰（机械改会留下续行变语法错误）
    let openBr = indexOfOr(t, "[")
    if (openBr >= 0 && indexOfOr(t[openBr..], "]") < 0) {
        out.tier = T_GUIDE
        out.note = "reqwest 的 features 是多行数组——机械合并会改坏结构，留人工"
        out.after = "reqwest = { version = \"…\", default-features = false, features = [原有 features…, \"rustls-tls\"] }"
        return lines
    }
    let featsRaw = featuresInnerOf(t)
    let compact = t.replace(" ", "")
    if (compact.contains("default-features=false") && featsRaw.contains("rustls-tls")) {
        out.note = "reqwest 已关默认特性且带 rustls-tls——跳过"
        return lines
    }
    if (compact.contains("\"native-tls\"") || compact.contains("\"default-tls\"") ||
        compact.contains("default-features=true")) {
        out.tier = T_GUIDE
        out.note = "reqwest 显式要了原生 TLS（native-tls / default-tls / default-features = true）——" +
            "换成 rustls 会改语义（可能真在依赖宿主证书存储），留人工"
        out.after = "reqwest = { version = \"…\", default-features = false, features = […, \"rustls-tls\"] }"
        return lines
    }
    let ver = depVersionOf(t)
    let minor = reqwestMinorOf(ver)
    if (ver == "" || minor < 0) {
        out.tier = T_GUIDE
        out.note = "reqwest 没写 version（git / path 依赖？）——版本特性集合未知，留人工"
        out.after = "reqwest 关掉 default-features 并补 rustls-tls（默认特性清单请查该版本的 Cargo.toml）"
        return lines
    }
    if (reqwestMajorOf(ver) == 0 && minor < 11) {
        out.tier = T_GUIDE
        out.note = "reqwest ${ver} 的默认特性集合与 0.11+ 不同——不机械补，留人工"
        out.after = "reqwest = { version = \"${ver}\", default-features = false, features = [原有 features…, \"rustls-tls\"] }"
        return lines
    }

    var merged = ArrayList<String>()
    if (featsRaw.trimAscii() != "") {
        for (seg in featsRaw.split(",", -1)) {
            let s = seg.trimAscii().replace("\"", "")
            if (s != "" && !merged.contains(s)) {
                merged.add(s)
            }
        }
    }
    if (!merged.contains("rustls-tls")) {
        merged.add("rustls-tls")
    }
    for (f in preservedDefaultFeatures(ver)) {
        if (!merged.contains(f)) {
            merged.add(f)
        }
    }
    var farr = ArrayList<String>()
    for (f in merged) {
        farr.add("\"${f}\"")
    }
    var joined = ""
    for (j in 0..farr.size) {
        if (j > 0) {
            joined += ", "
        }
        joined += farr[j]
    }
    // 保留原行里除 version / features / default-features 之外的键与行尾注释
    let extra = otherKeysOf(t, ["version", "features", "default-features"])
    let indent = leadingIndentOf(raw)
    var newline = "${indent}reqwest = { version = \"${ver}\", default-features = false, features = [${joined}]"
    if (extra != "") {
        newline += ", ${extra}"
    }
    newline += " }"
    let comment = trailingCommentOf(t)
    if (comment != "") {
        newline += " ${comment}"
    }
    let marker = "${indent}# reqwest 关掉默认的 default-tls（它拉 openssl-sys，交叉编译必报 " +
        "Could not find directory of OpenSSL），改 rustls —— lingqu R2-PORT-016"
    out.applied = true
    out.before = raw
    out.after = "${marker}\n${newline}"
    out.note = "reqwest 关默认特性 + 补 rustls-tls（含纯 Rust 默认项 ${preservedDefaultFeatures(ver).size} 个）"
    return spliceLines(lines, found, 1, [marker, newline])
}

/**
 * R2-PORT-018（0.39.178）：音频族移出 OHOS。
 *
 * 现场（HuLa 2026-12-01 真机实测，deps 侧 R2-DEPS-017 早已登记）：`alsa-sys ← alsa ← cpal ←
 * tauri-plugin-mic-recorder / rodio`，鸿蒙**没有 ALSA**，而 `target_os` 也是 linux
 * ⇒ 这条链被拉进交叉编译图，`alsa-sys` 的 build script 报
 * `pkg-config has not been configured to support cross-compilation`。
 * 问题是：deps 侧只**给建议**，没有谁机械执行 ⇒ 每轮都靠 agent 手改（本次真机跑正是栽在"知识在、手没动"）。
 * 这里做成确定性改造：把依赖行挪进 `[target.'cfg(not(target_env = "ohos"))'.dependencies]`；
 * 调用点仍需 cfg 门控（`#[cfg(not(target_env = "ohos"))]`）或改 ArkTS AudioKit 桥，note 里会点明。
 * 幂等：已在该段里的行不再挪动。
 */
func ruleAudioFamilyOffOhos(lines: ArrayList<String>, out: RuleOutcome): ArrayList<String> {
    let names = ["tauri-plugin-mic-recorder", "mic-recorder", "rodio", "cpal", "alsa-sys", "alsa"]
    var moved = ArrayList<String>()
    var kept = ArrayList<String>()
    var inNotOhos = false
    for (i in 0..lines.size) {
        let t = lines[i].trimAscii()
        if (t.startsWith("[")) {
            inNotOhos = sectionExcludesOhosOf(t)
        }
        var hit = false
        if (!inNotOhos && !t.startsWith("#")) {
            for (n in names) {
                if (t.startsWith("${n} ") || t.startsWith("${n}=")) {
                    hit = true
                    break
                }
            }
        }
        if (hit) {
            moved.add(lines[i])
        } else {
            kept.add(lines[i])
        }
    }
    if (moved.size == 0) {
        out.note = "没有需要在 OHOS 侧排除的音频族依赖——跳过"
        return lines
    }
    out.applied = true
    out.before = joinLines(moved.toArray())
    // 已有 not-ohos 段：插到段标题之后（**必须是覆盖所有桌面的段**——插进 linux-only 段会让
    // Windows/macOS 桌面丢掉这些插件，0.39.211 note-gen 实测）
    for (i in 0..kept.size) {
        let t = kept[i].trimAscii()
        if (sectionCoversAllDesktopsOf(t)) {
            var block = ArrayList<String>()
            block.add(kept[i])
            for (m in moved) {
                block.add(m)
            }
            out.after = joinLines(block.toArray())
            out.note = "音频族 ${moved.size} 个依赖并入已有的 not-ohos 段（调用点需 cfg 门控或改 ArkTS AudioKit 桥）"
            return spliceLines(kept, i, 1, block.toArray())
        }
    }
    // 没有该段：在 [profile 之前新建（保持 profile 在文件尾）
    var ins = kept.size
    for (i in 0..kept.size) {
        if (kept[i].trimAscii().startsWith("[profile")) {
            ins = i
            break
        }
    }
    var block = ArrayList<String>()
    block.add("# === lingqu: R2-PORT-018 ===")
    block.add("# OHOS 无 ALSA：音频族只在桌面目标编译（对应 deps 规则 R2-DEPS-017）")
    block.add("[target.'cfg(not(target_env = \"ohos\"))'.dependencies]")
    for (m in moved) {
        block.add(m)
    }
    out.after = joinLines(block.toArray())
    out.note = "音频族 ${moved.size} 个依赖移出 OHOS（新建 not-ohos 段；调用点需 cfg 门控或改 ArkTS AudioKit 桥）"
    return spliceLines(kept, ins, 0, block.toArray())
}

/**
 * 纯函数：这个依赖段是否**已经排除鸿蒙**（0.39.211）。
 *
 * 两种合法写法都要认：`cfg(not(target_env = "ohos"))` 与
 * `cfg(not(any(…, target_env = "ohos")))`。旧实现只认前者 ⇒ 025 在第二趟
 * `port --apply` 时会把已经搬进 `not(any(…ohos…))` 段的插件当成"还在通用段"再搬一次
 * （`idempotent=false`，note-gen 干净源实测）。
 */
public func sectionExcludesOhosOf(header: String): Bool {
    let h = header.replace("\\\"", "\"")
    if (!h.startsWith("[target") || !h.contains("dependencies")) {
        return false
    }
    return h.contains("not(target_env = \"ohos\")") || (h.contains("not(any(") && h.contains("ohos"))
}

/**
 * 纯函数：这个依赖段是否"覆盖除鸿蒙外的所有桌面"（0.39.211，note-gen 实测）。
 *
 * 为什么必须判：025 把 dialog / single-instance 移出鸿蒙时，如果插进
 * `[target.'cfg(all(target_os = "linux", not(target_env = "ohos")))'.dependencies]`，
 * **Windows / macOS 桌面上这两个插件就不存在了**——那等于把桌面功能改坏（比编译不过更糟，
 * 因为它是静默的）。
 *
 * 只接受两种形态：`cfg(not(target_env = "ohos"))` 或 `cfg(not(any(…android…ios…ohos…)))`；
 * 段头里带单一平台（`target_os = "linux" / "windows" / "macos"`）的一律不算。
 */
public func sectionCoversAllDesktopsOf(header: String): Bool {
    let h = header.replace("\\\"", "\"")
    if (!h.startsWith("[target") || !h.contains("dependencies")) {
        return false
    }
    let excludesOhos = h.contains("not(target_env = \"ohos\")") ||
        (h.contains("not(any(") && h.contains("ohos"))
    if (!excludesOhos) {
        return false
    }
    if (h.contains("target_os = \"linux\"") || h.contains("target_os = \"windows\"") ||
        h.contains("target_os = \"macos\"")) {
        return false
    }
    return true
}

/**
 * R2-PORT-025（2026-12-06 干净 HuLa 端到端实测）：`tauri-plugin-dialog` 移出 OHOS。
 *
 * 现场：干净工程跑完 `port --apply` 后交叉编译仍炸在
 * `failed to run custom build command for glib-sys v0.18.1`——`rfd ← tauri-plugin-dialog` 把
 * 整条 GTK 族拉进鸿蒙图（鸿蒙 `target_os` 也是 linux），而 rfd 的 build.rs 强制
 * `gtk3` / `xdg-portal` 二选一，两条在鸿蒙都不通。
 * 此前这一步是**手工改的**（AGENTS §4-250），端到端一跑就暴露"没被规则化"。
 *
 * 处置：把 `tauri-plugin-dialog` 挪进 `[target.'cfg(not(target_env = "ohos"))'.dependencies]`；
 * 注册侧的 cfg 门控由 R2-PORT-022 一并做（同一条插件链里）。
 * 幂等：已在该段里的行不再挪动。
 *
 * 0.39.211 扩展：清单加上 **`tauri-plugin-single-instance`**。现场（note-gen 干净源）：
 * `deep-link` 插件本身已声明在 not-ohos 段里，但通用段里的
 * `tauri-plugin-single-instance = { version = "2", features = ["deep-link"] }` 会**把 deep-link 特性
 * 再拉回目标图** ⇒ `tauri-plugin-deep-link` 编不过：`E0609: no field appimage on type tauri::Env`
 * （fork 的 `Env` 没有该字段）。单实例在鸿蒙上没有意义（系统本来就单实例）⇒ 随族移出。
 */
func ruleDialogOffOhos(lines: ArrayList<String>, out: RuleOutcome): ArrayList<String> {
    let names = ["tauri-plugin-dialog", "tauri-plugin-single-instance"]
    var moved = ArrayList<String>()
    var kept = ArrayList<String>()
    var inNotOhos = false
    for (i in 0..lines.size) {
        let t = lines[i].trimAscii()
        if (t.startsWith("[")) {
            inNotOhos = sectionExcludesOhosOf(t)
        }
        var hit = false
        if (!inNotOhos && !t.startsWith("#")) {
            for (n in names) {
                if (t.startsWith("${n} ") || t.startsWith("${n}=")) {
                    hit = true
                    break
                }
            }
        }
        if (hit) {
            moved.add(lines[i])
        } else {
            kept.add(lines[i])
        }
    }
    if (moved.size == 0) {
        out.note = "tauri-plugin-dialog 不在通用依赖段（或已移出）——跳过"
        return lines
    }
    out.applied = true
    out.before = joinLines(moved.toArray())
    // 只插进"除鸿蒙外所有平台"的段；linux-only 段会让 Windows/macOS 桌面丢插件（0.39.211 note-gen 实测）
    for (i in 0..kept.size) {
        let t = kept[i].trimAscii()
        if (sectionCoversAllDesktopsOf(t)) {
            var block = ArrayList<String>()
            block.add(kept[i])
            for (m in moved) {
                block.add(m)
            }
            out.after = joinLines(block.toArray())
            out.note = "tauri-plugin-dialog 并入已有的 not-ohos 段（rfd 的 GTK/D-Bus 后端鸿蒙都没有）"
            return spliceLines(kept, i, 1, block.toArray())
        }
    }
    var ins = kept.size
    for (i in 0..kept.size) {
        if (kept[i].trimAscii().startsWith("[profile")) {
            ins = i
            break
        }
    }
    var block = ArrayList<String>()
    block.add("# === lingqu: R2-PORT-025 ===")
    block.add("# OHOS 上 rfd 没有可用后端（gtk3 拉整条 GTK 链、xdg-portal 拉 D-Bus），")
    block.add("# 而鸿蒙 target_os 也是 linux ⇒ 它会被拉进交叉编译图并把 glib/atk/gdk/pango/cairo 全带进来。")
    block.add("[target.'cfg(not(target_env = \"ohos\"))'.dependencies]")
    for (m in moved) {
        block.add(m)
    }
    out.after = joinLines(block.toArray())
    out.note = "tauri-plugin-dialog 移出 OHOS（新建 not-ohos 段；注册侧由 R2-PORT-022 门控）"
    return spliceLines(kept, ins, 0, block.toArray())
}

/**
 * R2-PORT-019（0.39.186 新增，0.39.187 收窄）：not-ohos 段作用域检查（只报不写）。
 *
 * 现场（HuLa 2026-12-06 真机）：`[target.'cfg(not(target_env = "ohos"))'.dependencies]` 被插进
 * `[dependencies]` 中间 ⇒ 它后面那些**本该属于 `[dependencies]` 的普通依赖**全被划进"非鸿蒙"作用域，
 * 鸿蒙上少编一批 crate ⇒ `.so` 与"能跑"的那份差 0.8 MB、加载即 abort（`signal:6`，连入口第一行都没跑）。
 *
 * **判据为什么只盯"我们插入的那一段"（0.39.187 实测教训）**：第一版在 `[dependencies]` 之后
 * 一直认为还在 deps 里（直到 `[features]`/`[patch]`/`[profile]`/`[lib]`/`[build-dependencies]` 才复位），
 * 于是上游工程自带的 `[target."cfg(any(android,ios))".dependencies]` 等段**必然**被报成"插在中间"——
 * HuLa 的 android/ios/linux/macos/windows 五段全是这样，而这在 TOML 里完全正常（每个段头都会结束上一个表）。
 * 现在只取 `not(target_env = "ohos")` 那一段，看**段体内**有没有不属于音频族的普通依赖：
 * 有 ⇒ 说明插入时把 deps 尾巴圈进来了；没有 ⇒ 正常。
 */
func ruleCargoSectionScopeCheck(lines: ArrayList<String>, out: RuleOutcome): ArrayList<String> {
    let names = ["tauri-plugin-mic-recorder", "mic-recorder", "rodio", "cpal", "alsa-sys", "alsa"]
    var head = -1
    for (i in 0..lines.size) {
        let t = lines[i].trimAscii()
        if (t.startsWith("[target") && t.contains("not(target_env") && t.contains("ohos") &&
            t.contains("dependencies")) {
            head = i
            break
        }
    }
    if (head < 0) {
        out.note = "没有 not-ohos 段——作用域无需检查"
        return lines
    }
    var end = lines.size
    for (i in (head + 1)..lines.size) {
        if (lines[i].trimAscii().startsWith("[")) {
            end = i
            break
        }
    }
    var strangers = ArrayList<String>()
    var ours = 0
    for (i in (head + 1)..end) {
        let t = lines[i].trimAscii()
        if (t.size == 0 || t.startsWith("#")) {
            continue
        }
        var known = false
        for (n in names) {
            if (t.startsWith("${n} ") || t.startsWith("${n}=")) {
                known = true
                break
            }
        }
        if (known) {
            ours++
        } else {
            strangers.add(t)
        }
    }
    if (strangers.size > 0) {
        let sample = if (strangers.size > 3) {
            "${strangers[0]}；${strangers[1]}；${strangers[2]} …"
        } else {
            joinLines(strangers.toArray())
        }
        out.note = "not-ohos 段（第 ${head + 1} 行）里有 ${strangers.size} 个**不属于音频族**的依赖：" +
            "${sample} —— 若它们是原 `[dependencies]` 的尾巴（插入时被圈进来了），" +
            "它们会只在桌面目标编译、鸿蒙侧少编一批 crate，`.so` 加载即 abort（0.39.186 实测）。" +
            "修法：把 not-ohos 段整体移到所有普通依赖之后（与 android/ios 那几个 target 段并列）。" +
            "若是你有意放进去的桌面专属依赖，本提示可忽略。"
        return lines
    }
    out.note = "not-ohos 段内只有音频族 ${ours} 个依赖——作用域正常"
    return lines
}

/**
 * R2-PORT-020（0.39.187）：桌面专属依赖段（`not(any(android, ios))`）把 OHOS 也圈了进来。
 *
 * 现场（HuLa 2026-12-06 一键迁移，51 个编译错误）：`screenshots = "0.8.10"` 挂在
 * `[target."cfg(not(any(target_os = "android", target_os = "ios")))".dependencies]` 里，
 * 而鸿蒙既不是 android 也不是 ios ⇒ 整段进交叉编译图：`screenshots ← libwayshot ← nix 0.26.4`，
 * 在 OHOS 上 `libc` 缺 `__fsword_t` / `mq_open` / `aio_cancel`… ⇒ 47 个 E0308（§4-226 同族，
 * 那次是 GTK/ALSA/截屏三族；这次就是**截屏**那一族的具体成因）。
 *
 * 改法：段头含 `not(any(` + android + ios、且**不含** `target_env` ⇒ 在 `not(any(...))` 里补
 * `target_env = "ohos"`。幂等（补过就跳过）。调用点仍需 `#[cfg(not(target_env = "ohos"))]` 门控，
 * 或把该能力登记成平台限制。
 */
func ruleDesktopOnlyTargetOffOhos(lines: ArrayList<String>, out: RuleOutcome): ArrayList<String> {
    // 0.39.210：**一趟改完所有命中段头**。原实现在第一处命中就 return ⇒ 同一份 Cargo.toml 里
    // 既有 `not(any(android,ios))` 段又有 `cfg(target_os = "linux")` 段时，linux 段要等第二次
    // `port --apply` 才被处理（note-gen 干净源实测：run1 只改前一处、run2 才轮到 linux 段）。
    let result = ArrayList<String>()
    let befores = ArrayList<String>()
    let afters = ArrayList<String>()
    var deskFixed: Int64 = 0
    var linuxFixed: Int64 = 0
    for (i in 0..lines.size) {
        let t = lines[i].trimAscii()
        if (!t.startsWith("[target") || !t.contains("dependencies")) {
            result.add(lines[i])
            continue
        }
        // 形状 A：`not(any(…android…ios…))` 把 OHOS 也圈了进来
        if (t.contains("not(any(") && t.contains("android") && t.contains("ios") && !t.contains("target_env")) {
            let fixed = addOhosToNotAnyOf(lines[i])
            if (fixed != lines[i]) {
                result.add(fixed)
                befores.add(lines[i])
                afters.add(fixed)
                deskFixed += 1
                continue
            }
        }
        // 形状 B：linux / unix 专属段（鸿蒙 target_os 也是 linux）
        if (isLinuxOnlyTargetSectionOf(t)) {
            let fixed = narrowLinuxTargetSectionOf(lines[i])
            if (fixed != lines[i]) {
                result.add(fixed)
                befores.add(lines[i])
                afters.add(fixed)
                linuxFixed += 1
                continue
            }
        }
        result.add(lines[i])
    }
    if (deskFixed + linuxFixed == 0) {
        out.note = "没有需要收窄的桌面专属依赖段——跳过"
        return lines
    }
    out.applied = true
    out.before = joinLines(befores.toArray())
    out.after = joinLines(afters.toArray())
    var note = "段头收窄：not(any(android,ios)) ${deskFixed} 处、linux/unix 专属段 ${linuxFixed} 处"
    if (deskFixed > 0) {
        note += "（桌面段里的 screenshots / autostart / single-instance / updater 在鸿蒙上不编译，" +
            "调用点需 cfg 门控或登记平台限制）"
    }
    if (linuxFixed > 0) {
        note += "（linux 段里的 keyring/secret-service 会经 zbus 拉进 nix，而 nix 在 OHOS 上编不过）"
    }
    out.note = note
    return result
}

/**
 * 纯函数：把 `not(any(…))` 补成 `not(any(…, target_env = "ohos"))`。
 *
 * 必须按**括号配对**找 `any(` 的收尾——cfg 里常嵌套（`not(any(…)))`），
 * "遇到第一个 `)` 就插"会插错位置、把注释/引号切坏。
 */
public func addOhosToNotAnyOf(line: String): String {
    let key = "not(any("
    var idx: Int64 = -1
    match (line.indexOf(key)) {
        case Some(v) => idx = v
        case None => ()
    }
    if (idx < 0) {
        return line
    }
    let bytes = line.toArray()
    var depth = 0
    var close: Int64 = -1
    var i = idx + key.size - 1
    while (i < bytes.size) {
        if (bytes[i] == 40) {
            depth += 1
        } else if (bytes[i] == 41) {
            depth -= 1
            if (depth == 0) {
                close = i
                break
            }
        }
        i += 1
    }
    if (close < 0) {
        return line
    }
    let head = line[0..close]
    // 引号风格必须跟含 cfg 的 TOML 串一致：双引号基本串里内层引号要转义，
    // 单引号字面串里直接写 `"`——不能看「行里是否已有转义引号」来猜（#23）
    let lit = if (cfgInBasicStringOf(line[0..idx])) {
        "\\\"ohos\\\""
    } else {
        "\"ohos\""
    }
    return head + ", target_env = " + lit + line[close..]
}

/**
 * cfg 表达式所在 TOML 串是不是**双引号基本串**（`"cfg(...)"`）：是 ⇒ 内层引号写成 `\"`；
 * 单引号字面串（`'cfg(...)'`）⇒ 原样写 `"`（#23）。判据看 cfg 前面最近的那个引号字符。
 */
func cfgInBasicStringOf(textBeforeCfg: String): Bool {
    var lastQuote: Byte = 0
    for (b in textBeforeCfg.toArray()) {
        if (b == 34u8 || b == 39u8) {
            lastQuote = b
        }
    }
    if (lastQuote == 0) {
        // 认不出外层引号：退回旧判据（已有转义引号就按转义写）
        return textBeforeCfg.contains("\\\"")
    }
    return lastQuote == 34u8
}

/**
 * 纯函数：段头是否是「linux / unix 专属依赖段」（0.39.209，note-gen 实测的那一族）。
 *
 * 为什么必须单独认：鸿蒙的 **`target_os` 也是 `linux`**，所以
 * `[target.'cfg(target_os = "linux")'.dependencies]` 在鸿蒙上**照样命中**——
 * note-gen 就是这么把 `keyring → zbus → nix 0.29` 拉进目标图的（nix 在 OHOS 上编不过）。
 *
 * 判据刻意收窄：只认 `target_os = "linux"` 与 `cfg(unix)` 两种写法，且**段头里出现
 * android/ios/windows/macos 一律不碰**（那些段自有别的分支）；已含 `target_env` 的视为处理过。
 */
public func isLinuxOnlyTargetSectionOf(header: String): Bool {
    // 必须容忍缩进：调用方可能传原始行（带空格），也可能传 trim 过的段头
    let h = header.trimAscii().replace("\\\"", "\"")
    if (!h.startsWith("[target") || !h.contains("dependencies")) {
        return false
    }
    if (h.contains("target_env")) {
        return false
    }
    if (!h.contains("cfg(")) {
        return false
    }
    if (h.contains("android") || h.contains("ios") || h.contains("windows") || h.contains("macos")) {
        return false
    }
    if (h.contains("target_os = \"linux\"")) {
        return true
    }
    // `cfg(unix)` 单独一节（`not(unix)` 在鸿蒙上本来就不成立，不必动）
    if (h.contains("cfg(unix)")) {
        return true
    }
    return false
}

/**
 * 纯函数：把 linux / unix 专属依赖段整体包一层 `all(<原条件>, not(target_env = "ohos"))`。
 *
 * 不直接把 `not(target_env = "ohos")` 塞进 `any(...)` 里——那语义是错的
 * （`any(linux, not(ohos))` 在鸿蒙上因 linux=true 照样成立）。
 * 引号风格跟段头一致（转义形态见 `addOhosToNotAnyOf` 的注释）。
 */
public func narrowLinuxTargetSectionOf(header: String): String {
    let core = header.trimAscii()
    if (!isLinuxOnlyTargetSectionOf(core)) {
        return header
    }
    let indent = leadingIndentOf(header)
    let key = "cfg("
    var start: Int64 = -1
    match (core.indexOf(key)) {
        case Some(v) => start = v
        case None => ()
    }
    if (start < 0) {
        return header
    }
    let bs = core.toArray()
    var depth: Int64 = 0
    var close: Int64 = -1
    var i = start + Int64(key.size) - 1
    while (i < Int64(bs.size)) {
        if (bs[i] == 40) {
            depth += 1
        } else if (bs[i] == 41) {
            depth -= 1
            if (depth == 0) {
                close = i
                break
            }
        }
        i += 1
    }
    if (close < 0) {
        return header
    }
    let expr = core[start + Int64(key.size)..close]
    let lit = if (cfgInBasicStringOf(core[0..start])) {
        "\\\"ohos\\\""
    } else {
        "\"ohos\""
    }
    return indent + core[0..start] + key + "all(" + expr + ", not(target_env = " + lit + "))" + core[close..]
}

// ===== 规则执行器（T4-1 的"跑"半边）=====/** 对 Cargo.toml 文本按序执行六条规则；幂等——改过的文件再跑 applied 全 false */
// ===== R2-PORT-028（0.39.211）：reqwest 的 TLS 后端族 =====

/**
 * 纯函数：把依赖行里的 reqwest 特性 `"default-tls"` 换成 `"rustls-tls"`。
 *
 * `default-tls` = `native-tls`，交叉编译（目标平台没有 OpenSSL 开发包）时必报
 * `Could not find directory of OpenSSL installation`。
 */
public func swapDefaultTlsOf(line: String): String {
    if (!line.contains("\"default-tls\"")) {
        return line
    }
    return line.replace("\"default-tls\"", "\"rustls-tls\"")
}

/** 从 `text` 里找最后一个 `ch` 的下标（没有返回 -1） */
func lastIndexOfOf(text: String, ch: String): Int64 {
    let bs = text.toArray()
    let pat = ch.toArray()
    if (pat.size == 0 || bs.size < pat.size) {
        return -1
    }
    var i = Int64(bs.size) - Int64(pat.size)
    while (i >= 0) {
        var j: Int64 = 0
        var hit = true
        while (j < Int64(pat.size)) {
            if (bs[i + j] != pat[j]) {
                hit = false
                break
            }
            j += 1
        }
        if (hit) {
            return i
        }
        i -= 1
    }
    return -1
}

/**
 * 纯函数：把「default 特性会开 `reqwest/default`（⇒ native-tls ⇒ openssl-sys）」的依赖改到 rustls 后端。
 *
 * 现场（note-gen 迁移前 `ef932ee`，2026-12-07）：`reqwest_dav 0.2.1` 的
 * `[features] default = ["reqwest/default"]`，而工程写的是 `reqwest_dav = "=0.2.1"`（带默认特性）
 * ⇒ 目标图里 `native-tls ← hyper-tls ← reqwest ← reqwest_dav` ⇒ `openssl-sys` 直接失败。
 * 它**自己就有 `rustls-tls` 特性** ⇒ 换后端即可，**不要摘掉依赖**（WebDAV 还得用；摘了是丢能力）。
 *
 * 只处理两种可机械改写的形态（字符串版本 / 单行内联表）；多行 features 与认不出的形状原样返回，
 * 由调用方报"需人工"。
 */
public func rewriteTlsFamilyDepOf(line: String, name: String): String {
    let t = line.trimAscii()
    if (!(t.startsWith(name + " ") || t.startsWith(name + "="))) {
        return line
    }
    let swapped = swapDefaultTlsOf(line)
    let tt = swapped.trimAscii()
    // 幂等判据：默认特性已关**且**已含 rustls-tls
    // （旧判据只看两个串同时出现，default-features = true 会被误判成已换好，#22）
    if (tlsFamilySwappedOf(tt)) {
        return swapped
    }
    let indent = leadingIndentOf(line)
    // 形态 A：`name = "=0.2.1"`（可能带行尾注释）
    if (!tt.contains("{")) {
        let eq = indexOfOr(tt, "=")
        if (eq < 0) {
            return swapped
        }
        let verRaw = tt[(eq + 1)..].trimAscii()
        if (!verRaw.startsWith("\"")) {
            return swapped
        }
        let verLen = quotedLiteralLenOf(verRaw)
        if (verLen <= 0) {
            return swapped
        }
        let ver = verRaw[0..verLen]
        let tail = verRaw[verLen..].trimAscii()
        // 行尾 `# comment` 不能拼进内联表，保留在 `}` 之外（#22）
        let comment = if (tail.startsWith("#")) { " " + tail } else { "" }
        return indent + name + " = { version = " + ver +
            ", default-features = false, features = [\"rustls-tls\"] }" + comment
    }
    // 形态 B：单行内联表
    let lb = indexOfOr(tt, "{")
    let rb = lastIndexOfOf(tt, "}")
    if (lb < 0 || rb < 0 || rb <= lb) {
        return swapped
    }
    var body = tt[(lb + 1)..rb].trimAscii()
    let tail = tt[(rb + 1)..].trimAscii()
    let comment = if (tail.startsWith("#")) { " " + tail } else { "" }
    // 键名精确识别 features（`body.contains("features")` 会命中 default-features）
    let fk = featuresKeyPosOf(body)
    if (fk >= 0) {
        let fb = indexOfOr(body[(fk + 8)..], "[")
        if (fb < 0) {
            return swapped
        }
        let absFb = fk + 8 + fb
        let feRel = indexOfOr(body[(absFb + 1)..], "]")
        if (feRel < 0) {
            // 多行 features：机械合并会改坏结构，留人工
            return swapped
        }
        let absFe = absFb + 1 + feRel
        let inner = body[(absFb + 1)..absFe].trimAscii()
        if (!inner.contains("\"rustls-tls\"")) {
            var ni = inner
            if (ni.size > 0) {
                ni += ", "
            }
            ni += "\"rustls-tls\""
            body = body[0..(absFb + 1)] + ni + body[absFe..]
        }
    } else {
        if (body.size > 0) {
            body += ", "
        }
        body += "features = [\"rustls-tls\"]"
    }
    if (body.contains("default-features = true")) {
        body = body.replace("default-features = true", "default-features = false")
    } else if (body.contains("default-features=true")) {
        body = body.replace("default-features=true", "default-features=false")
    } else if (!body.contains("default-features")) {
        body = "default-features = false, " + body
    }
    return indent + name + " = { " + body + " }" + comment
}

/** 依赖行是否已换成 rustls 后端：`default-features = false`（任意空白写法）且已含 `rustls-tls` */
func tlsFamilySwappedOf(t: String): Bool {
    if (!t.contains("\"rustls-tls\"")) {
        return false
    }
    return t.contains("default-features = false") || t.contains("default-features=false")
}

/** 从开引号起的字符串字面量长度（含两端引号；不合法给 -1） */
func quotedLiteralLenOf(s: String): Int64 {
    if (!s.startsWith("\"")) {
        return -1
    }
    let bytes = s.toArray()
    var i: Int64 = 1
    while (i < Int64(bytes.size)) {
        let b = bytes[i]
        if (b == 92u8) {          // '\\'：跳过转义字符
            i += 2
            continue
        }
        if (b == 34u8) {          // '"'
            return i + 1
        }
        i += 1
    }
    return -1
}

/** 纯函数：在内联表 body 里找 `features` **键**的位置（排除 default-features 等）；没有给 -1 */
func featuresKeyPosOf(body: String): Int64 {
    let bytes = body.toArray()
    var searchFrom: Int64 = 0
    while (searchFrom < Int64(bytes.size)) {
        let rel = match (body[searchFrom..].indexOf("features")) {
            case Some(v) => v
            case None => -1
        }
        if (rel < 0) {
            return -1
        }
        let p = searchFrom + rel
        var prevOk = true
        if (p > 0) {
            let pc = bytes[p - 1]
            if ((pc >= 65u8 && pc <= 90u8) || (pc >= 97u8 && pc <= 122u8) ||
                (pc >= 48u8 && pc <= 57u8) || pc == 95u8 || pc == 45u8) {
                prevOk = false
            }
        }
        var j = p + 8
        while (j < Int64(bytes.size) && (bytes[j] == 32u8 || bytes[j] == 9u8)) {
            j += 1
        }
        let nextOk = j < Int64(bytes.size) && bytes[j] == 61u8
        if (prevOk && nextOk) {
            return p
        }
        searchFrom = p + 1
    }
    return -1
}

/**
 * R2-PORT-028：reqwest 的 TLS 后端族（当前证据清单只有 `reqwest_dav`）。
 *
 * 判据：这些 crate 的 `default` 特性会开 `reqwest/default`（⇒ native-tls ⇒ openssl-sys），
 * 交叉编译必失败；它们都自带 `rustls-tls`，换后端即可，**不摘依赖**。
 */
func ruleTlsFamily(lines: ArrayList<String>, out: RuleOutcome): ArrayList<String> {
    let names = ["reqwest_dav"]
    let result = ArrayList<String>()
    let befores = ArrayList<String>()
    let afters = ArrayList<String>()
    var fixed: Int64 = 0
    for (i in 0..lines.size) {
        var changed = false
        for (n in names) {
            let w = rewriteTlsFamilyDepOf(lines[i], n)
            if (w != lines[i]) {
                befores.add(lines[i])
                afters.add(w)
                result.add(w)
                changed = true
                fixed += 1
                break
            }
        }
        if (!changed) {
            result.add(lines[i])
        }
    }
    if (fixed == 0) {
        out.note = "没有需要换 TLS 后端的依赖（reqwest_dav 未声明或已换 rustls）——跳过"
        return lines
    }
    out.applied = true
    out.before = joinLines(befores.toArray())
    out.after = joinLines(afters.toArray())
    out.note = "reqwest 的 TLS 后端换成 rustls（${fixed} 处）：`default-tls`/`native-tls` 会拉 openssl-sys，" +
        "交叉编译必报 Could not find directory of OpenSSL；功能不丢（WebDAV 仍走 https）"
    return result
}

public func applyCargoTomlRules(text: String): PortResult {
    var lines = ArrayList<String>()
    for (l in text.split("\n", -1)) {
        lines.add(l)
    }
    let res = PortResult()

    // 001 cdylib
    var o1 = RuleOutcome("R2-PORT-001", false, "", "", "")
    lines = ruleCdylib(lines, o1)
    res.outcomes.add(o1)

    // 002 tauri 钉版
    var o2 = RuleOutcome("R2-PORT-002", false, "", "", "")
    lines = ruleTauriPin(lines, o2)
    res.outcomes.add(o2)

    // 003 tauri-build 钉版
    var o3 = RuleOutcome("R2-PORT-003", false, "", "", "")
    lines = ruleTauriBuildPin(lines, o3)
    res.outcomes.add(o3)

    // 004 wry 钉版
    var o4 = RuleOutcome("R2-PORT-004", false, "", "", "")
    lines = ruleWryPin(lines, o4)
    res.outcomes.add(o4)

    // 005 OHOS target 段
    var o5 = RuleOutcome("R2-PORT-005", false, "", "", "")
    lines = ruleOhosTargetDeps(lines, o5)
    res.outcomes.add(o5)

    // 006 patch 段
    var o6 = RuleOutcome("R2-PORT-006", false, "", "", "")
    lines = rulePatchSection(lines, o6)
    res.outcomes.add(o6)

    // 016 reqwest TLS 栈（0.39.99：default-tls 拉 openssl-sys，交叉编译必失败）
    var o16 = RuleOutcome("R2-PORT-016", false, "", "", "")
    lines = ruleReqwestRustls(lines, o16)
    res.outcomes.add(o16)

    // 019 段作用域检查（只报不写；0.39.186 白屏真因）
    var o19 = RuleOutcome("R2-PORT-019", false, "", "", "")
    lines = ruleCargoSectionScopeCheck(lines, o19)
    res.outcomes.add(o19)

    // 018 音频族移出 OHOS（0.39.178：deps 侧 R2-DEPS-017 只有建议，这里把它机械执行）
    var o18 = RuleOutcome("R2-PORT-018", false, "", "", "")
    lines = ruleAudioFamilyOffOhos(lines, o18)
    res.outcomes.add(o18)

    // 020 桌面专属段（not(any(android,ios))）收窄掉 OHOS（0.39.187：screenshots→nix 在 OHOS 必炸）
    var o20 = RuleOutcome("R2-PORT-020", false, "", "", "")
    lines = ruleDesktopOnlyTargetOffOhos(lines, o20)
    res.outcomes.add(o20)

    // 025 tauri-plugin-dialog 移出 OHOS（2026-12-06 干净 HuLa 端到端：不挪就走 GTK 族、glib-sys 必炸）
    var o25 = RuleOutcome("R2-PORT-025", false, "", "", "")
    lines = ruleDialogOffOhos(lines, o25)
    res.outcomes.add(o25)

    // 027 桌面专属能力 crate → 提示套 ArkTS 桥模板（只报不写；0.39.202）
    var o27 = RuleOutcome("R2-PORT-027", false, "", "", "")
    ruleDesktopCrateBridgeHint(text, o27)
    res.outcomes.add(o27)

    // 028 reqwest 的 TLS 后端族（0.39.211）：reqwest_dav 的 default 会开 reqwest/default ⇒ openssl-sys
    var o28 = RuleOutcome("R2-PORT-028", false, "", "", "")
    lines = ruleTlsFamily(lines, o28)
    res.outcomes.add(o28)

    // 拼回全文（保留原换行风格：统一 \n；以换行结尾的输入末尾也补回换行）
    var sb = ""
    for (i in 0..lines.size) {
        if (i > 0) {
            sb += "\n"
        }
        sb += lines[i]
    }
    if (text.endsWith("\n") && !sb.endsWith("\n")) {
        sb += "\n"
    }
    res.afterText = sb
    return res
}

/**
 * R2-PORT-027（0.39.202，**只报不写**）：桌面专属"能力"crate 提示走 ArkTS 桥模板。
 *
 * 为什么需要：这些 crate 在鸿蒙上**不是"平台没能力"，而是"我们没桥"**——
 * `rfd`（文件框）、`clipboard-rs`、`keyring`、`notify-rust`、`global-hotkey`、`screenshots`
 * 都有对应的系统 API（`@kit.ShareKit` / `AssetStoreKit` / `notificationManager` /
 * `inputConsumer` / `CameraKit` / `AudioKit` / `DocumentViewPicker` …），
 * 只是 Rust 侧没有落地实现。此前这些都靠"撞一次坑记一条 AGENTS"传播，下一个工程仍要重写一遍。
 *
 * 处置：提示去套 `skills/t2h-ohos-port/templates/arkts_dispatch.ets` + `ohos_bridge.rs`
 * 的「复制 → 改 cmd → 注册」三步；**不许直接登记 limit**（写了桥 ≠ 可用，要真机验到画面/状态）。
 *
 * 只报不写：桥怎么接取决于业务（cmd 名、payload、要不要权限），机械替换会写出编不过的代码。
 */
func ruleDesktopCrateBridgeHint(tomlText: String, out: RuleOutcome): Unit {
    let names = ["rfd", "clipboard-rs", "keyring", "notify-rust", "global-hotkey",
        "screenshots", "tauri-plugin-notification", "tauri-plugin-clipboard-manager",
        "tauri-plugin-global-shortcut", "tauri-plugin-opener"]
    let hits = ArrayList<String>()
    for (n in names) {
        if (tomlText.contains("${n} =") || tomlText.contains("${n}=")) {
            addUniqueOf(hits, n)
        }
    }
    out.tier = T_GUIDE
    if (hits.size == 0) {
        out.note = "没有桌面专属能力 crate——不需要桥"
        return
    }
    var list = ""
    var i: Int64 = 0
    for (h in hits) {
        if (i > 0) {
            list += "、"
        }
        list += h
        i += 1
    }
    out.note = "命中 ${hits.size} 个桌面专属能力 crate（${list}）：鸿蒙侧有系统等价 API ⇒ 照 " +
        "`skills/t2h-ohos-port/templates/arkts_dispatch.ets` 的「复制 → 改 cmd → 注册」三步套桥；" +
        "**别直接登记 limit**（写了桥 ≠ 可用，要真机验到画面或活动状态）"
}

/** 幂等自检（T4-6）：对结果再跑一遍，返回是否已稳定（applied 全 false） */
public func isIdempotent(res: PortResult): Bool {
    let second = applyCargoTomlRules(res.afterText)
    return second.appliedCount() == 0
}

// ===== T4-6 的另一半：回滚单元映射 =====
//
// 0.11.0 把 apply 的备份从「单文件 `<工程>-Cargo.toml.bak`」改成「逐文件
// `.lingqu/port/<工程>/<文件名>.bak`」，但 t2h:revert 没跟着改——它还在找旧路径，
// 于是**回滚从 0.11.0 起一直是坏的**（报"没有备份可回滚"），且即使找到也只回滚
// Cargo.toml，其余 4 个被改文件留在原地。这里把「备份文件名 ↔ 工程内目标路径」
// 的映射抽成纯函数，命令层只做 IO，映射本身可单测（D-009）。

/** apply 写出的备份文件名（与 PortCommand 的落盘分支一一对应） */
public let BAK_CARGO = "Cargo.toml.bak"
public let BAK_TOOLCHAIN = "rust-toolchain.toml.bak"
public let BAK_CARGO_CONFIG = "cargo-config.toml.bak"
public let BAK_LIBRS = "lib.rs.bak"
public let BAK_INDEX = "index.html.bak"
/** R2-PORT-015：gen/ohos/entry/hvigorfile.ts 的备份名（0.39.53） */
public let BAK_HVIGORFILE = "hvigorfile.ts.bak"
/** R2-PORT-021：EntryAbility.ets 的备份名（0.39.190，鸿蒙黑屏根因） */
public let BAK_ENTRYABILITY = "EntryAbility.ets.bak"

/** 一个回滚单元：备份文件名 + 工程内相对目标路径（空串 = 由命令层按工程结构解析） */
public class RevertPair {
    public var backupFile: String
    public var relTarget: String

    public init(backupFile: String, relTarget: String) {
        this.backupFile = backupFile
        this.relTarget = relTarget
    }
}

/** apply 的备份目录（**相对工程根**）；拼绝对路径走命令层的 `portBackupDirOf`，两边同源 */
public func backupRelDirOf(safeName: String): String {
    return ".lingqu/port/${safeName}"
}

/** 回滚目标的相对基准：**含 Cargo.toml 的那层**（传统工程是 `src-tauri/`，扁平工程是工程根） */
public let REL_SRC = "<src>/"
/** 回滚目标的相对基准：工程根 */
public let REL_PROJECT = "<project>/"

/** 旧版（<=0.10.0）的单文件备份路径——revert 兼容它，避免升级后旧备份变孤儿 */
public func legacyCargoBakOf(safeName: String): String {
    return ".lingqu/port/${safeName}-Cargo.toml.bak"
}

/**
 * 回滚单元全表（顺序即回滚顺序：Cargo.toml 最后写，先回滚依赖链再回滚配置）。
 * Cargo.toml 的 relTarget 为空串——它可能在 src-tauri/ 也可能在工程根，命令层用
 * cargoTomlPathOf 解析后再回滚，不在这里猜。
 *
 * 0.39.81 修：以前这里每条都写死 `src-tauri/...`，扁平布局工程（`rust-music-2` 的
 * `src-tauri` 就在工程根）回滚时**一个文件都对不上**，提示"没有备份可回滚"。
 * 现在用 REL_SRC / REL_PROJECT 标记，由 `resolveRevertTarget` 按实际布局解析。
 */
public func revertPairs(): ArrayList<RevertPair> {
    let out = ArrayList<RevertPair>()
    out.add(RevertPair(BAK_TOOLCHAIN, REL_SRC + "rust-toolchain.toml"))
    out.add(RevertPair(BAK_CARGO_CONFIG, REL_SRC + ".cargo/config.toml"))
    out.add(RevertPair(BAK_LIBRS, REL_SRC + "src/lib.rs"))
    out.add(RevertPair(BAK_INDEX, REL_PROJECT + "index.html"))
    // R2-PORT-015（0.39.53）：回滚时把 hvigorfile.ts 还原成带 tauri 钩子的原样
    out.add(RevertPair(BAK_HVIGORFILE, REL_SRC + "gen/ohos/entry/hvigorfile.ts"))
    // R2-PORT-021（0.39.190）：回滚时把 EntryAbility.ets 还原成带 getUIContext() 的原样
    out.add(RevertPair(BAK_ENTRYABILITY, REL_SRC + "gen/ohos/entry/src/main/ets/entryability/EntryAbility.ets"))
    out.add(RevertPair(BAK_CARGO, ""))
    return out
}

/**
 * 回滚目标绝对路径（纯函数）。`srcDir` = 含 Cargo.toml 的那层目录（可能为空 = 工程里没有 Cargo.toml）。
 *
 * 解析不出（该用 src 目录但 srcDir 为空）时返回空串，由命令层计入 skipped——
 * **不猜路径**，猜错会写到工程外的别处去。
 */
public func resolveRevertTarget(relTarget: String, projectDir: String, srcDir: String,
    cargoTomlPath: String): String {
    if (relTarget.size == 0) {
        return cargoTomlPath
    }
    if (relTarget.startsWith(REL_SRC)) {
        if (srcDir.size == 0) {
            return ""
        }
        return "${srcDir}/${relTarget[REL_SRC.size..]}"
    }
    if (relTarget.startsWith(REL_PROJECT)) {
        return "${projectDir}/${relTarget[REL_PROJECT.size..]}"
    }
    return "${projectDir}/${relTarget}"
}

/** decisions.json 的 schema（与 `t2h:decisions` 一致） */
public let DECISIONS_SCHEMA = "lingqu/decisions/v1"

/**
 * decisions.json 的内容（纯函数）：保留既有 `items`（人工决策），只替换 `portRun` 块。
 *
 * 为什么 port 要落这份：以前**只有记过一条人工决策**才会生成 `decisions.json`，
 * 于是"这个工程跑过 port 没有"在断点板和 agent 上下文里无从判断——观测侧只能靠
 * `.lingqu/port/<工程>/` 备份目录猜（§4-58 记录的正是这个窟窿）。现在 port 每次跑完
 * 都把本轮摘要写进来：跑过 / 写过什么 / 几条要人拍板，都有据可查。
 *
 * 合并规则：`existing` 解析失败（坏文件）按空 `items` 起，但**不抹掉** portRun 以外的
 * 未知字段是不做的——本文件归灵渠所有，schema 由这里定义。
 */
public func decisionsJsonWithPortRun(existing: String, projectName: String, apply: Bool,
    applied: Int64, autoCount: Int64, humanCount: Int64, atMillis: Int64,
    outcomes: ArrayList<String>): String {
    var items = JsonArray()
    try {
        let root = JsonValue.fromStr(existing)
        match (root.kind()) {
            case JsonKind.JsObject => match (root.asObject().get("items")) {
                case Some(v) => items = v.asArray()
                case None => ()
            }
            case _ => ()
        }
    } catch (e: Exception) {
        let _ = e  // 坏文件：items 按空表起，portRun 照写（观测侧至少还认得出"跑过"）
    }
    var run = JsonObject()
    run.put("apply", JsonBool(apply))
    run.put("applied", JsonInt(applied))
    run.put("auto", JsonInt(autoCount))
    run.put("human", JsonInt(humanCount))
    run.put("at", JsonInt(atMillis))
    var outs = JsonArray()
    for (o in outcomes) {
        outs.add(JsonString(o))
    }
    run.put("outcomes", outs)
    var root = JsonObject()
    root.put("schema", JsonString(DECISIONS_SCHEMA))
    root.put("project", JsonString(projectName))
    root.put("items", items)
    root.put("portRun", run)
    return root.toJsonString()
}

/** 从 decisions.json 文本里取「本轮 port 跑过的时刻」（纯函数；没有 portRun → -1） */
public func portRunAtOf(text: String): Int64 {
    if (text.size == 0) {
        return -1
    }
    try {
        let root = JsonValue.fromStr(text)
        match (root.kind()) {
            case JsonKind.JsObject =>
                match (root.asObject().get("portRun")) {
                    case Some(v) => match (v.asObject().get("at")) {
                        case Some(t) => match (t.kind()) {
                            case JsonKind.JsInt => return t.asInt().getValue()
                            case _ => return -1
                        }
                        case None => return -1
                    }
                    case None => return -1
                }
            case _ => return -1
        }
    } catch (e: Exception) {
        return -1
    }
    return -1
}
