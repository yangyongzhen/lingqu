package lingqu.compiler

import std.collection.*
import stdx.encoding.json.*

/*
 * T5-3 HAP 装配的纯函数半边：解析 hvigor 输出 + 扫 HAP（zip）条目做"死资源"校验。
 *
 * 实测口径（2026-10-30，habit-tree @ ohos，DevEco 6.1.1.300 / hvigor 6.24.4）：
 *   · 装配命令（不依赖 PATH，全用 DevEco 自带的 node + hvigorw.js）：
 *       <DEVECO_HOME>\tools\node\node.exe <DEVECO_HOME>\tools\hvigor\bin\hvigorw.js
 *         --mode module -p product=default assembleHap --no-daemon
 *     运行目录 = <src-tauri>/gen/ohos
 *   · 必需环境变量：DEVECO_HOME、DEVECO_SDK_HOME（= <DEVECO_HOME>\sdk）、
 *     OHOS_HOME（= <DEVECO_HOME>\sdk\default\openharmony）、NATIVE_OHOS_SDK
 *   · 装配前必须 `ohpm install --all`（否则 ArkTS 报 Cannot find module '@ohos-rs/ability'）
 *   · 产物：entry/build/default/outputs/default/entry-default-{signed,unsigned}.hap
 *   · 真机 HAP 里**没有 rawfile 目录**（前端被编进 .so），所以 rawfile 出现即为死资源
 */

/**
 * 从 `EntryAbility.ets` 文本里取 `public moduleName: string = "grove_lib"` 的值。
 *
 * 为什么要它：HAP 里必须出现 **`lib<moduleName>.so`** 才是"应用代码打进去了"。
 * 只看"有没有 arm64 的 .so"会被 DevEco 模板自带的 `libentry.so`（几 KB 的 `add` 示例桩）
 * 骗过去——2026-10-31 真机实测就是这么放过一个白屏 HAP 的。
 */
public func entryModuleNameOf(etsText: String): String {
    let key = "moduleName"
    let kb = key.toArray()
    let bytes = etsText.toArray()
    var from: Int64 = 0
    while (from + kb.size <= bytes.size) {
        // 手动找 key（String.indexOf 带起点参数在不同版本上不一致，别赌）
        var hit = true
        for (k in 0..kb.size) {
            if (bytes[from + k] != kb[k]) {
                hit = false
                break
            }
        }
        if (!hit) {
            from++
            continue
        }
        var i = from + kb.size
        while (i < bytes.size && bytes[i] != 61 && bytes[i] != 10 && bytes[i] != 59) {
            i++
        }
        if (i < bytes.size && bytes[i] == 61) {
            i++
            while (i < bytes.size && bytes[i] != 34 && bytes[i] != 39 && bytes[i] != 10 && bytes[i] != 59) {
                i++
            }
            if (i < bytes.size && (bytes[i] == 34 || bytes[i] == 39)) {
                let q = bytes[i]
                i++
                let begin = i
                while (i < bytes.size && bytes[i] != q) {
                    i++
                }
                if (i < bytes.size) {
                    let v = String.fromUtf8(bytes[begin..i]).trimAscii()
                    if (v != "") {
                        return v
                    }
                }
            }
        }
        from++
    }
    return ""
}

/** 期望的 .so 文件名：moduleName → `lib<name>.so`（`moduleName` 为空时返回 ""） */
public func expectedSoNameOf(moduleName: String): String {
    let m = moduleName.trimAscii()
    if (m == "") {
        return ""
    }
    // 有人会把 lib/.so 一起写进来，容错处理
    var base = m
    if (base.startsWith("lib")) {
        base = base[3..]
    }
    if (base.endsWith(".so")) {
        base = base[0..(base.size - 3)]
    }
    return "lib${base}.so"
}

/** HAP 里是否包含指定名字的 .so（`libs/arm64-v8a/<name>`，忽略大小写） */
public func hapHasSo(entries: HapEntries, soName: String): Bool {
    if (soName == "") {
        return false
    }
    let want = lowerAsciiOf(soName)
    for (n in entries.arm64Sos) {
        // 条目名形如 libs/arm64-v8a/libgrove_lib.so，比末段
        if (lowerAsciiOf(fileNameOf(n)) == want) {
            return true
        }
    }
    return false
}

/** hvigor 输出解析结果 */public class HvigorResult {
    public var built: Bool = false
    public var errorCount: Int64 = 0
    public var firstError: String = ""
    /** 输出里出现的 .hap 文件名（signed / unsigned 都收） */
    public var hapNames: ArrayList<String> = ArrayList<String>()

    public func toJson(): JsonObject {
        var o = JsonObject()
        o.put("built", JsonBool(this.built))
        o.put("errorCount", JsonInt(this.errorCount))
        o.put("firstError", JsonString(this.firstError))
        var arr = JsonArray()
        for (n in this.hapNames) {
            arr.add(JsonString(n))
        }
        o.put("hapNames", arr)
        return o
    }
}

/**
 * 纯函数：取行内的鸿蒙/hvigor 错误码（`ERROR: 11014003 …`、`00303074`、`9568322` 这类 6 位以上数字）。
 * 取不到返回空串。
 */
public func hvigorErrorCodeOf(line: String): String {
    let bytes = line.toArray()
    let n = Int64(bytes.size)
    var i: Int64 = 0
    while (i < n) {
        if (bytes[i] >= 48 && bytes[i] <= 57) {
            var j = i
            while (j < n && bytes[j] >= 48 && bytes[j] <= 57) {
                j += 1
            }
            if (j - i >= 6) {
                return line[i..j]
            }
            i = j
        } else {
            i += 1
        }
    }
    return ""
}

/**
 * 纯函数：一行 hvigor 错误的「指路显著性」评分（#8）。
 *
 * 只认 ≥6 位错误码会漏掉大量无码失败（如 `ArkTS Compiler Error: ...`、口令不对、权限不足）——
 * 它们排在 `Failed :entry:default@xxx` 之后，却才是真正原因。
 * 3 = 带错误码；2 = 命中高信息量关键词；1 = 普通 ERROR 行（含 task 失败行）。
 */
public func hvigorErrorSignificanceOf(line: String): Int64 {
    let t = line.trimAscii()
    if (t.size == 0) {
        return 0
    }
    if (hvigorErrorCodeOf(t) != "") {
        return 3
    }
    let low = t.toAsciiLower()
    for (k in ["arkts compiler error", "password", "permission", "not found", "no such file",
               "certificate", "keystore", "ohpm error"]) {
        if (low.contains(k)) {
            return 2
        }
    }
    return 1
}

/**
 * 纯函数：从候选错误行里挑**最能指路**的那条——按 `hvigorErrorSignificanceOf` 取最高分，
 * 同分取最先出现的（都没有码/关键词时退回第一条）。
 *
 * 为什么必须这样（0.39.212，rust-music-3 一键迁移实测）：hvigor 输出顺序是
 * `> hvigor ERROR: Failed :entry:default@SignHap...` 在前、真正的原因
 * `ERROR: 11014003 Init keystore failed / keystore password was incorrect` 在后。
 * 取第一条 ⇒ 落档 `firstError` 只有"某个 task 失败"，人（和 agent）还得自己扒日志；
 * 而 11014003 一句话就指明"口令不对、要 --newKeys"。
 */
public func pickFirstErrorOf(candidates: ArrayList<String>): String {
    var best = ""
    var bestScore: Int64 = 0
    for (l in candidates) {
        let t = l.trimAscii()
        if (t.size == 0) {
            continue
        }
        let score = hvigorErrorSignificanceOf(t)
        if (score > bestScore) {
            best = t
            bestScore = score
        }
    }
    return best
}

/** 解析 hvigor 的 stdout/stderr：成功标志 + 错误行 + 产物名 */
public func parseHvigorOutput(text: String): HvigorResult {
    let r = HvigorResult()
    let errs = ArrayList<String>()
    for (raw in text.split("\n", -1)) {
        let line = stripAnsi(raw).trimAscii()
        if (line.size == 0) {
            continue
        }
        if (line.contains("BUILD SUCCESSFUL")) {
            r.built = true
        }
        let isErr = line.startsWith("ERROR") || line.contains("ArkTS Compiler Error") || line.contains("> hvigor ERROR")
        if (isErr) {
            r.errorCount += 1
            errs.add(line)
        }
        if (line.contains(".hap")) {
            let name = hapNameIn(line)
            if (name != "" && !r.hapNames.contains(name)) {
                r.hapNames.add(name)
            }
        }
    }
    // 出现 BUILD FAILED 时不要被前面误判
    if (text.contains("BUILD FAILED")) {
        r.built = false
    }
    // 带错误码的那行更能指路（见 pickFirstErrorOf 的注释）
    r.firstError = pickFirstErrorOf(errs)
    return r
}

/** 从一行里挑出 `xxx.hap` 文件名（只取末段，去掉日志前缀与引号） */
public func hapNameIn(line: String): String {
    let idx = line.indexOf(".hap")
    match (idx) {
        case Some(i) =>
            var start = i
            while (start > 0) {
                let b = line.toArray()[start - 1]
                // 允许字母数字 _ - . / \
                let isName = (b >= 48 && b <= 57) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || b == 95 || b == 45 || b == 46 || b == 47 || b == 92
                if (isName) {
                    start -= 1
                } else {
                    break
                }
            }
            let full = line[start..(i + 4)]
            let sep = lastSepIndex(full)
            if (sep >= 0) {
                return full[(sep + 1)..]
            }
            return full
        case None => return ""
    }
}

/**
 * 逐字节把命令行输出转成文本，**非法字节换成 `?`，绝不抛异常**（0.39.51）。
 *
 * 为什么必须有它（实测事故，2026-11-01 20:42，juCang）：
 *   agent 跑 `t2h:hap` → `IllegalArgumentException: Invalid utf8 byte sequence` → 落档写成
 *   「HAP 0 字节 / arm64 条目 0」→ 整条迁移停在那里，而 agent 那一轮的轮次预算（40）刚好用完，
 *   于是界面只剩一句「回合结束 · 轮次 41」。
 *   罪魁是 `stripAnsi` 里 `out += String.fromUtf8([bytes[i]])`：**中文一个字节不是合法 UTF-8**，
 *   hvigor / ohpm / cmd 的输出里中文与 GBK 段都很常见，一碰就炸。
 * 纪律：`String.fromUtf8` 只对整个**合法序列**用；逐字节一律走这里（AGENTS §4-41 / §4-62）。
 */
public func lenientUtf8(bytes: Array<Byte>): String {
    let out = ArrayList<Byte>()
    var i: Int64 = 0
    while (i < bytes.size) {
        let b = Int64(bytes[i])
        var need: Int64 = 0
        if (b < 128) {
            // ASCII：原样
            out.add(bytes[i])
            i += 1
            continue
        } else if (b >= 0xC2 && b <= 0xDF) {
            need = 1
        } else if (b >= 0xE0 && b <= 0xEF) {
            need = 2
        } else if (b >= 0xF0 && b <= 0xF4) {
            need = 3
        } else {
            // 0x80..0xC1（野续字节）与 0xF5..0xFF：不可能是合法首字节
            need = -1
        }
        var ok = need > 0
        if (ok) {
            var k: Int64 = 1
            while (k <= need) {
                if (i + k >= bytes.size) {
                    ok = false
                    break
                }
                let c = Int64(bytes[i + k])
                if (c < 128 || c > 191) {
                    ok = false
                    break
                }
                k += 1
            }
        }
        if (!ok) {
            out.add(UInt8(63))   // '?'
            i += 1
            continue
        }
        var k2: Int64 = 0
        while (k2 <= need) {
            out.add(bytes[i + k2])
            k2 += 1
        }
        i += need + 1
    }
    return String.fromUtf8(out.toArray())
}

/**
 * 纯函数：按字节取前缀，但**只在完整字符边界切**（#28）。
 *
 * 直接 `s[0..maxBytes]` 切在中文多字节字符中间会抛 `Invalid utf8 byte sequence`。
 */
public func utf8PrefixOf(s: String, maxBytes: Int64): String {
    if (maxBytes <= 0) {
        return ""
    }
    let bytes = s.toArray()
    if (Int64(bytes.size) <= maxBytes) {
        return s
    }
    var n = maxBytes
    // bytes[n] 是切点之后的第一个字节：只要它还是续字节（10xxxxxx），切点就往前挪
    while (n > 0 && ((Int64(bytes[n]) & 0xC0) == 0x80)) {
        n -= 1
    }
    return String.fromUtf8(bytes[0..n])
}

/** 纯函数：按字节取尾部，起点落在续字节上就往后挪到下一个字符首字节（#28） */
public func utf8TailOf(s: String, n: Int64): String {
    if (n <= 0) {
        return ""
    }
    let bytes = s.toArray()
    if (Int64(bytes.size) <= n) {
        return s
    }
    var start = Int64(bytes.size) - n
    while (start < Int64(bytes.size) && ((Int64(bytes[start]) & 0xC0) == 0x80)) {
        start += 1
    }
    return String.fromUtf8(bytes[start..])
}

/** 去掉 ANSI 颜色转义（hvigor 输出带色，不剥会让 startsWith 判断失效） */
public func stripAnsi(s: String): String {
    let bytes = s.toArray()
    let out = ArrayList<Byte>()
    var i: Int64 = 0
    while (i < bytes.size) {
        if (bytes[i] == 27 && i + 1 < bytes.size && bytes[i + 1] == 91) {
            // ESC [ ... m  → 跳过直到 'm'
            var j = i + 2
            while (j < bytes.size) {
                let b = bytes[j]
                if ((b >= 65 && b <= 90) || (b >= 97 && b <= 122)) {
                    break
                }
                j += 1
            }
            i = if (j < bytes.size) { j + 1 } else { bytes.size }
            continue
        }
        out.add(bytes[i])
        i += 1
    }
    return lenientUtf8(out.toArray())
}

/** HAP（zip）里的关键条目扫描结果 */
public class HapEntries {
    public var hasModuleJson: Bool = false
    public var hasArm64So: Bool = false
    /** 出现的 arm64 .so 条目名 */
    public var arm64Sos: ArrayList<String> = ArrayList<String>()
    /** rawfile/ 相关条目数（>0 = 有死资源） */
    public var rawfileCount: Int64 = 0
    public var rawfileNames: ArrayList<String> = ArrayList<String>()

    public func ok(): Bool {
        return this.hasModuleJson && this.hasArm64So && this.rawfileCount == 0
    }

    public func toJson(): JsonObject {
        var o = JsonObject()
        o.put("ok", JsonBool(this.ok()))
        o.put("hasModuleJson", JsonBool(this.hasModuleJson))
        o.put("hasArm64So", JsonBool(this.hasArm64So))
        var arr = JsonArray()
        for (s in this.arm64Sos) {
            arr.add(JsonString(s))
        }
        o.put("arm64Sos", arr)
        o.put("rawfileCount", JsonInt(this.rawfileCount))
        var rf = JsonArray()
        for (s in this.rawfileNames) {
            rf.add(JsonString(s))
        }
        o.put("rawfileNames", rf)
        return o
    }
}

/**
 * 扫 HAP 字节流里的 zip 条目名（zip 把文件名明文存在本地头与中央目录里，
 * 所以字节扫描足够，不需要解压——HAP 里的 .so 是 deflate 压缩的，名字仍在）。
 *
 * 实现注意：HAP 是 MB 级二进制，**先一次性做成"ASCII 视图"字节数组**再扫，
 * 不要边扫边 `String +=`（那是 O(n²)，1.4 MB 就会卡成秒级）。
 */
public func scanHapEntries(data: Array<UInt8>): HapEntries {
    let e = HapEntries()
    // ASCII 视图：可打印字节照原样，其它换成 0（0 不会出现在我们找的 needle 里）
    let view: Array<UInt8> = Array<UInt8>(data.size, repeat: 0)
    for (i in 0..data.size) {
        let b = data[i]
        if (b >= 32 && b <= 126) {
            view[i] = b
        }
    }
    e.hasModuleJson = findBytes(view, "module.json", 0) >= 0

    // libs/arm64-v8a 下的 .so 条目
    var i: Int64 = 0
    while (true) {
        let idx = findBytes(view, "libs/arm64-v8a/", i)
        if (idx < 0) {
            break
        }
        var j = idx + "libs/arm64-v8a/".size
        while (j < view.size && isNameByte(view[j])) {
            j += 1
        }
        // 0.39.136：相邻条目在字节流里可能**紧贴**（zip 名字区之间没有分隔符，而 `isNameByte`
        // 又允许 `/` 与 `-`），贪婪吃到段尾会拼出假条目 —— 真机实测拿到过
        // `libdbx_lib.solibs/arm64-v8a/libentry.so`（§4-196 同族：从二进制按"连续合法字符"取串，
        // 永远要假设旁边就挨着别的串）。名字到**第一个** `.so` 就该结束。
        let soEnd = firstSuffixEndOf(view, idx + "libs/arm64-v8a/".size, j, ".so")
        if (soEnd > 0) {
            let name = String.fromUtf8(view[idx..soEnd])
            e.hasArm64So = true
            if (!e.arm64Sos.contains(name)) {
                e.arm64Sos.add(name)
            }
        }
        // 从下一个字节继续扫，而不是跳到 j：紧贴的那一条同样以 `libs/arm64-v8a/` 开头，
        // 跳过去就等于把它漏掉（dedup 由 contains 兜住）。
        i = idx + 1
    }

    // rawfile/（死资源：前端已编进 .so，真机产物里不该有）
    var k: Int64 = 0
    while (true) {
        let idx = findBytes(view, "rawfile/", k)
        if (idx < 0) {
            break
        }
        var j = idx + "rawfile/".size
        while (j < view.size && (isNameByte(view[j]) || view[j] == 47)) {
            j += 1
        }
        let name = String.fromUtf8(view[idx..j])
        e.rawfileCount += 1
        if (!e.rawfileNames.contains(name) && e.rawfileNames.size < 20) {
            e.rawfileNames.add(name)
        }
        k = if (j > idx) { j } else { idx + 1 }
    }
    return e
}

/** 文件名里允许的字节（字母数字 _ - . /） */
func isNameByte(b: UInt8): Bool {
    if ((b >= 48 && b <= 57) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122)) {
        return true
    }
    return b == 95 || b == 45 || b == 46 || b == 47
}

/** 在字节数组里从 from 起找 needle 首次出现的位置；没有返回 -1 */
func findBytes(data: Array<UInt8>, needle: String, from: Int64): Int64 {
    let n = needle.toArray()
    if (n.size == 0 || data.size < n.size) {
        return -1
    }
    var i = if (from < 0) { 0 } else { from }
    while (i + n.size <= data.size) {
        var hit = true
        for (k in 0..n.size) {
            if (data[i + k] != n[k]) {
                hit = false
                break
            }
        }
        if (hit) {
            return i
        }
        i += 1
    }
    return -1
}

/**
 * 在 `[s, e)` 里找 `suffix` **首次出现处的结尾位置**（返回 exclusive end）；没有返回 -1。
 *
 * 用途：从 zip 名字区那种"没有分隔符"的字节流里取条目名时，名字必须截到第一个已知后缀
 * （`.so`）为止——贪婪吃到段尾会把下一条目拼进来（真机实测拿到过
 * `libdbx_lib.solibs/arm64-v8a/libentry.so`，§4-196 同族）。
 */
func firstSuffixEndOf(data: Array<UInt8>, s: Int64, e: Int64, suffix: String): Int64 {
    let sb = suffix.toArray()
    if (sb.size == 0 || e - s < sb.size) {
        return -1
    }
    var p = s
    while (p + sb.size <= e) {
        var hit = true
        for (k in 0..sb.size) {
            if (data[p + k] != sb[k]) {
                hit = false
                break
            }
        }
        if (hit) {
            return p + sb.size
        }
        p += 1
    }
    return -1
}

/** 解析 hvigor 日志文本并做 HAP 校验的总入口（命令层负责 IO，本函数只做判断） */
public func hapVerifyOf(hapBytes: Array<UInt8>): HapEntries {
    return scanHapEntries(hapBytes)
}

/**
 * 纯函数：`ohpm` 用哪种方式拉起（0.39.91）。
 *
 * 现场（rust-music-3，2026-11-08）：`t2h:hap` 在装配前要 `ohpm install --all`，
 * 代码直接 `executeWithOutput("<DevEco>/tools/ohpm/bin/ohpm.bat", …)`，Windows 上
 * 报 **`Created process failed, errMessage: "The system cannot find the file specified."`**
 * —— 文件明明存在，因为 **CreateProcess 不能直启 `.bat`**（得经 cmd.exe 或 node）。
 * 后果不是一句报错：hap 连红四轮，agent 只能自己手工 `ohpm install` 再重跑才过，
 * 白烧轮次（ADR D-015 里最贵的东西）。
 *
 * 所以判据是"用哪个启动器"，而不是"文件在不在"：
 *   · Windows + 有 node 与 `pm-cli.js` → `node`（与 hvigor 同款，实测可跑，且不经 shell）
 *   · 否则有 `ohpm.bat` → `bat`（POSIX 下正常）
 *   · 都没有 → 空串（调用方如实报"缺 ohpm"，不要静默跳过）
 */
/** 宿主是否 Windows（编译期分支，同 cjh_host.cj 的写法） */
@When[os == "Windows"]
public func hostIsWindows(): Bool {
    return true
}

@When[os != "Windows"]
public func hostIsWindows(): Bool {
    return false
}

public func ohpmLauncherOf(isWindows: Bool, nodeExists: Bool, cliJsExists: Bool,
    batExists: Bool): String {
    if (isWindows) {
        if (nodeExists && cliJsExists) {
            return "node"
        }
        if (batExists) {
            return "bat"
        }
        return ""
    }
    if (batExists) {
        return "bat"
    }
    if (nodeExists && cliJsExists) {
        return "node"
    }
    return ""
}

/**
 * 纯函数：`ohpm install` 的参数（0.39.163）。
 *
 * `--no-link` = **用复制代替符号链接**。Windows 上建 symlink 需要「开发者模式」
 * （`AllowDevelopmentWithoutDevLicense=1`）或管理员权限，否则 ohpm 必报：
 *
 *   00625004 SymLink Dir Failed → EPERM: operation not permitted, symlink …
 *
 * 现场（HuLa，2026-12-01）：`t2h:hap` 只看退出码，于是落档写成
 * `built=false / errorCount=0 / firstError=""`，闸只说「assembleHap 没成功」——
 * agent 看不到真因，只能自己 `dir /AL`、robocopy 搬目录瞎摸（白烧轮次，D-015）。
 * 所以失败后按 symlink 特征自动用 `--no-link` 重试一次；复制慢一点、费点盘，
 * 但不需要任何特权，比"跑不起来"好。
 */
public func ohpmInstallArgsOf(noLink: Bool): Array<String> {
    if (noLink) {
        return ["install", "--all", "--no-link"]
    }
    return ["install", "--all"]
}

/** 从 ohpm 输出里按优先级挑一行错误：0 = EPERM/无权限，1 = symlink/0062500x，2 = 泛 ERROR 行 */
func pickOhpmErrLineOf(src: String, tier: Int64): String {
    for (ln in src.split("\n", -1)) {
        let t = ln.trimAscii()
        if (t == "") {
            continue
        }
        if (tier == 0) {
            // 最指路的一行：`EPERM: operation not permitted, symlink …`
            if (t.indexOf("EPERM").isSome() || t.indexOf("permitted").isSome()) {
                return t
            }
        } else if (tier == 1) {
            if (t.indexOf("SymLink").isSome() || t.indexOf("symlink").isSome() ||
                t.indexOf("0062500").isSome()) {
                return t
            }
        } else if (t.indexOf("ERROR").isSome() || t.indexOf("Error:").isSome()) {
            return t
        }
    }
    return ""
}

/** 纯函数：ohpm 的输出是不是"符号链接建不了"这一类（决定要不要用 `--no-link` 重试） */
public func symlinkDeniedOf(text: String): Bool {
    if (text.indexOf("EPERM").isSome()) {
        return true
    }
    if (text.indexOf("SymLink Dir Failed").isSome()) {
        return true
    }
    if (text.indexOf("00625004").isSome()) {
        return true
    }
    return text.indexOf("symlink").isSome() && text.indexOf("permitted").isSome()
}

/**
 * 纯函数：把 ohpm 失败翻成**一句能行动的原因**（进闸门与 `firstError`）。
 *
 * 挑第一条带 `EPERM` / `ERROR` / `Error:` 的行；挑不到就退回前两行。都要截断——
 * ohpm 的 symlink 报错单行可到 600+ 字符，整段塞进落档会把真正的原因埋掉。
 */
public func ohpmFailureReasonOf(errText: String, outText: String, triedNoLink: Bool): String {
    var src = errText
    if (src.trimAscii() == "") {
        src = outText
    }
    // 优先挑"EPERM / 无权限"那一行（它才指路），再退回 symlink 行，最后才退回泛泛的 ERROR 行
    var picked = pickOhpmErrLineOf(src, 0)
    if (picked == "") {
        picked = pickOhpmErrLineOf(src, 1)
    }
    if (picked == "") {
        picked = pickOhpmErrLineOf(src, 2)
    }
    if (picked == "") {
        picked = firstLines(src, 2).trimAscii()
    }
    if (picked.size > 240) {
        picked = utf8PrefixOf(picked, 240) + "…"
    }
    if (picked == "") {
        picked = "ohpm 没有输出错误行（看 .lingqu/hap/<工程>.log 的 [ohpm install] 段）"
    } else if (triedNoLink && symlinkDeniedOf(src)) {
        picked = "（已用 --no-link 重试仍未过）" + picked
    }
    return picked
}
