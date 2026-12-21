package lingqu.tests

import std.collection.*
import std.fs.*
import lingqu.compiler.*
import lingqu.port.*

/*
 * T5-3 单测：hvigor 输出解析 + HAP 条目扫描 + HAP 装配闸（纯函数，D-009）。
 *
 * fixture 来自 2026-10-30 的真实运行（已剥 ANSI、裁剪）：
 *   samples/evidence/hvigor-assemble-hap.log  —— 成功那次（PackageHap + SignHap + BUILD SUCCESSFUL）
 *   samples/evidence/hvigor-arkts-error.log   —— 失败那次（ArkTS 缺 @ohos-rs/ability）
 */

func readLog(name: String): String {
    return String.fromUtf8(File.readFrom("samples/evidence/${name}"))
}

@Test
public func testParseHvigorSuccess(): Unit {
    let r = parseHvigorOutput(readLog("hvigor-assemble-hap.log"))
    @Assert(r.built, true)
    @Assert(r.errorCount, 0)
}

@Test
public func testParseHvigorFailure(): Unit {
    let r = parseHvigorOutput(readLog("hvigor-arkts-error.log"))
    @Assert(r.built, false)
    @Assert(r.errorCount > 0, true)
    @Assert(r.firstError.contains("ERROR"), true)
}

@Test
public func testParseHvigorBuildFailedWins(): Unit {
    // 边界：日志里既有 SUCCESSFUL 字样又有 BUILD FAILED（多模块时的常见噪声）→ 以 FAILED 为准
    let text = "> hvigor Finished :entry:assembleHap... after 1 ms\n" +
        "> hvigor BUILD FAILED in 2 s\n"
    @Assert(parseHvigorOutput(text).built, false)
    // 只有 SUCCESSFUL → true
    @Assert(parseHvigorOutput("> hvigor BUILD SUCCESSFUL in 11 s 441 ms\n").built, true)
    // 空输入
    @Assert(parseHvigorOutput("").built, false)
}

@Test
public func testHapNameIn(): Unit {
    @Assert(hapNameIn("> hvigor Finished :entry:assembleHap → entry/build/default/outputs/default/entry-default-signed.hap"),
        "entry-default-signed.hap")
    @Assert(hapNameIn("no hap here"), "")
    // 带引号/分隔符也能取到末段
    @Assert(hapNameIn("write \"a/b/entry-default.hap\""), "entry-default.hap")
}

@Test
public func testStripAnsi(): Unit {
    let colored = "\u{1b}[91mERROR\u{1b}[39m: boom"
    @Assert(stripAnsi(colored), "ERROR: boom")
    @Assert(stripAnsi("no color"), "no color")
}

/** 造一段"像 zip 的"字节流：只放文件名，够 scanHapEntries 扫 */
func zipish(names: Array<String>): Array<UInt8> {
    var s = ""
    for (n in names) {
        // zip 本地头里文件名前有个固定字节区，这里用 0 分隔模拟
        s += "\u{0}\u{0}" + n + "\u{0}"
    }
    return s.toArray()
}

@Test
public func testScanHapEntriesHealthy(): Unit {
    // 真实 HAP 里出现过的条目（1.40 MB 的 entry-default-signed.hap）
    let data = zipish(["module.json", "modules.abc", "libs/arm64-v8a/libentry.so",
        "pkgContextInfo.json", "resources/base/media/startIcon.png"])
    let e = scanHapEntries(data)
    @Assert(e.hasModuleJson, true)
    @Assert(e.hasArm64So, true)
    @Assert(e.arm64Sos.size, 1)
    @Assert(e.arm64Sos[0], "libs/arm64-v8a/libentry.so")
    @Assert(e.rawfileCount, 0)
    @Assert(e.ok(), true)
}

/*
 * 0.39.136 复现（真机 dbx）：HAP 落档里 `entries.arm64Sos` 出现过
 * `libdbx_lib.solibs/arm64-v8a/libentry.so` 这种**两个条目粘成一条**的假条目。
 *
 * 根因：zip 名字区之间没有分隔符，而 `isNameByte` 允许 `/` 与 `-`，贪婪吃到段尾就会把
 * 下一条目拼进来（与前端指纹闸的键粘连同族，§4-196）。名字必须截到**第一个** `.so`。
 */
@Test
public func testScanHapEntriesGluedSoNames(): Unit {
    // 两个条目紧贴、中间没有任何分隔字节
    let glued = "\u{0}libs/arm64-v8a/libdbx_lib.solibs/arm64-v8a/libentry.so\u{0}".toArray()
    let e = scanHapEntries(glued)
    @Assert(e.hasArm64So, true)
    // 不许出现"两个路径拼在一起"的假条目
    for (n in e.arm64Sos) {
        @Assert(n.endsWith(".so"), true)
        var slashCount: Int64 = 0
        for (b in n.toArray()) {
            if (b == 47) {
                slashCount += 1
            }
        }
        @Assert(slashCount, 2)
    }
    @Assert(e.arm64Sos.contains("libs/arm64-v8a/libdbx_lib.so"), true)
    // 紧贴的第二条同样要被扫到（不能因为跳段而漏掉应用自己的 .so）
    @Assert(e.arm64Sos.contains("libs/arm64-v8a/libentry.so"), true)
}

@Test
public func testScanHapEntriesFindsRawfile(): Unit {    // 死资源：前端已在 .so 里，rawfile 下的副本读不到
    let data = zipish(["module.json", "libs/arm64-v8a/libentry.so",
        "rawfile/index.html", "rawfile/assets/index-AAA.js"])
    let e = scanHapEntries(data)
    @Assert(e.rawfileCount >= 2, true)
    @Assert(e.rawfileNames[0].startsWith("rawfile/"), true)
    @Assert(e.ok(), false)
}

@Test
public func testScanHapEntriesEdgeCases(): Unit {
    let empty: Array<UInt8> = []
    let e = scanHapEntries(empty)
    @Assert(e.hasModuleJson, false)
    @Assert(e.rawfileCount, 0)
    // 有 module.json 但没有 arm64 .so → 不 ok
    let onlyJson = scanHapEntries(zipish(["module.json"]))
    @Assert(onlyJson.hasModuleJson, true)
    @Assert(onlyJson.ok(), false)
    // 任意二进制噪声不炸
    let noise: Array<UInt8> = [0, 255, 1, 2, 3]
    @Assert(scanHapEntries(noise).ok(), false)
}

@Test
public func testHapGate(): Unit {
    // 干净：装配成功 + 有 module.json + 有 arm64 .so + 无 rawfile + 期望的 .so 在包里
    @Assert(checkHapGate(true, true, true, 0, "libgrove_lib.so", true).passed, true)
    // 装配失败
    let notBuilt = checkHapGate(false, false, false, 0, "libgrove_lib.so", false)
    @Assert(notBuilt.passed, false)
    @Assert(notBuilt.failures[0].contains("assembleHap"), true)
    // 缺 module.json
    let noJson = checkHapGate(true, false, true, 0, "libgrove_lib.so", true)
    @Assert(noJson.passed, false)
    @Assert(noJson.failures[0].contains("module.json"), true)
    // 缺 arm64 .so
    let noSo = checkHapGate(true, true, false, 0, "libgrove_lib.so", false)
    @Assert(noSo.passed, false)
    @Assert(noSo.failures[0].contains("libs/arm64-v8a"), true)
    // 有 rawfile 死资源
    let dead = checkHapGate(true, true, true, 3, "libgrove_lib.so", true)
    @Assert(dead.passed, false)
    @Assert(dead.failures[0].contains("死资源"), true)
    // ★ 2026-10-31 真机白屏的复现用例：HAP 里有 arm64 .so，但只有模板的 libentry.so，
    //   **应用自己的 libgrove_lib.so 没打进去** → 必须报失败（以前这条会放过）
    let wrongSo = checkHapGate(true, true, true, 0, "libgrove_lib.so", false)
    @Assert(wrongSo.passed, false)
    @Assert(wrongSo.failures[0].contains("libgrove_lib.so"), true)
    // 拿不到 moduleName 时（expectedSo 为空）不硬要求，只保留其它判定
    @Assert(checkHapGate(true, true, true, 0, "", false).passed, true)
}

/* ---------- 应用自己的 .so：从 EntryAbility 推导 + 在 HAP 条目里核对 ---------- */

const ENTRY_ABILITY_ETS = """
import { RustAbility } from '@ohos-rs/ability'

export default class EntryAbility extends RustAbility {
  // change to dynamic library name
  public moduleName: string = "grove_lib"
  public defaultPage: boolean = true;
  public mode: 'xcomponent' | 'webview' = 'webview'
}
"""

@Test
public func testEntryModuleNameAndSoName(): Unit {
    // 从真实的 EntryAbility.ets 形状里取 moduleName
    @Assert(entryModuleNameOf(ENTRY_ABILITY_ETS), "grove_lib")
    // 单引号 / 带 lib 与 .so 的写法都容错
    @Assert(entryModuleNameOf("public moduleName: string = 'demo_app'"), "demo_app")
    @Assert(expectedSoNameOf("grove_lib"), "libgrove_lib.so")
    @Assert(expectedSoNameOf("libgrove_lib.so"), "libgrove_lib.so")
    @Assert(expectedSoNameOf(""), "")
    // 没有 moduleName 的文本 → 空（不要瞎猜）
    @Assert(entryModuleNameOf("export default class X {}"), "")
    @Assert(expectedSoNameOf(entryModuleNameOf("no module here")), "")
}

@Test
public func testHapHasExpectedSo(): Unit {
    // 真实形状：模板 stub + 应用 .so
    let entries = scanHapEntries(zipish([
        "libs/arm64-v8a/libentry.so",
        "libs/arm64-v8a/libc++_shared.so",
        "libs/arm64-v8a/libgrove_lib.so",
        "module.json"
    ]))
    @Assert(hapHasSo(entries, "libgrove_lib.so"), true)
    @Assert(hapHasSo(entries, "LIBGROVE_LIB.SO"), true)      // 大小写不敏感
    @Assert(hapHasSo(entries, "libother.so"), false)
    // 白屏那次的真实情况：只有模板 stub → 找不到应用的 .so
    let onlyStub = scanHapEntries(zipish(["libs/arm64-v8a/libentry.so", "module.json"]))
    @Assert(hapHasSo(onlyStub, "libgrove_lib.so"), false)
    @Assert(hapHasSo(onlyStub, ""), false)
}

// ============================================================
// 0.39.9：HAP 闸的签名根因提示（hapSignHint）
// ============================================================
//
// 复现的缺陷：装配失败时闸只说「assembleHap 没成功（看 hvigor 输出与 .lingqu/hap/<工程>.log）」——
// 人得自己翻几十行 task 日志才知道是签名材料包名不一致（00303074）。真实日志证据：
// m3u8dl-tauri（com.atomgit.m3u8dl_tauri）写回一份**文件齐全**的 probe 材料后仍然失败，
// 报错就是 00303074；这说明"换成现存材料"并不是解法。

@Test
public func testHapSignHintBundleMismatch(): Unit {
    let log = """
    > hvigor ERROR: Failed :entry:default@SignHap...
    > hvigor ERROR: 00303074 Configuration Error
    Error Message: The bundleName in app.json5/hvigorfile.ts does not match the bundleName in the generated SigningConfigs. At file: E:/x/build-profile.json5
    > hvigor ERROR: BUILD FAILED in 11 s 128 ms
    """
    let hint = hapSignHint(log)
    @Assert(hint.contains("00303074"), true)
    @Assert(hint.contains("包名"), true)
    @Assert(hint.contains("DevEco"), true)      // 正解必须写出来，别只报现象
    // 没命中时不许瞎猜
    @Assert(hapSignHint("hvigor Finished :entry:default@PackageHap"), "")
    @Assert(hapSignHint(""), "")
}

@Test
public func testHapSignHintMissingMaterial(): Unit {
    let log = "hvigor ERROR 00303107 Configuration Error: Invalid storeFile value. Make sure it is not null or empty."
    let hint = hapSignHint(log)
    @Assert(hint.contains("00303107"), true)
    @Assert(hint.contains("不存在"), true)
    @Assert(hint.contains("签名体检"), true)
    // 两条都命中时先报包名那条（更根因）
    let both = hapSignHint(log + "\n00303074 Configuration Error")
    @Assert(both.contains("00303074"), true)
}

// 0.39.212（rust-music-3 一键迁移实测）：材料齐全、包名也对，但口令解不开 .p12。
// 现场 hvigor 原文：`> hvigor ERROR: Failed :entry:default@SignHap...` 在前，
// `ERROR: 11014003 Init keystore failed / keystore password was incorrect` 在后。
@Test
public func testHapSignHintKeystorePassword(): Unit {
    let log = """
    > hvigor ERROR: Failed :entry:default@SignHap...
    > hvigor ERROR: Tools execution failed.
    12-08 20:53:46.524  ERROR -
    ERROR: 11014003 Init keystore failed
    Error Message: keystore password was incorrect
    > hvigor ERROR: BUILD FAILED in 4 s 458 ms
    """
    let hint = hapSignHint(log)
    @Assert(hint.contains("11014003"), true)
    // 必须点明"别猜口令 / 别重装依赖"，并给可照做的命令
    @Assert(hint.contains("newKeys"), true)
    @Assert(hint.contains("口令"), true)
    // 同族但不同成因的两条不许互相抢：只有 11111002 时不能报成口令问题
    @Assert(hapSignHint("hvigor ERROR: 11111002 Signature material verification failed").contains("11014003"), false)
}

// 0.39.212：firstError 必须挑**带错误码**的那条（否则落档里只剩"某个 task 失败"）
@Test
public func testPickFirstErrorPrefersCodedLine(): Unit {
    let errs = ArrayList<String>()
    errs.add("> hvigor ERROR: Failed :entry:default@SignHap...")
    errs.add("> hvigor ERROR: Tools execution failed.")
    errs.add("ERROR: 11014003 Init keystore failed")
    @Expect(pickFirstErrorOf(errs), "ERROR: 11014003 Init keystore failed")
    // 都没有错误码 ⇒ 退回第一条（不许返回空）
    let plain = ArrayList<String>()
    plain.add("> hvigor ERROR: Failed :entry:default@CompileArkTS")
    plain.add("Error Message: something broke")
    @Expect(pickFirstErrorOf(plain), "> hvigor ERROR: Failed :entry:default@CompileArkTS")
    // 空清单 ⇒ 空串
    let none = ArrayList<String>()
    @Expect(pickFirstErrorOf(none), "")
}

@Test
public func testPickFirstErrorPrefersArkTsErrorWithoutCode(): Unit {
    // #8：无 6 位错误码的 ArkTS 编译错误比 task 失败行更该被选出来
    let errs = ArrayList<String>()
    errs.add("> hvigor ERROR: Failed :entry:default@CompileArkTS")
    errs.add("> hvigor ERROR: ArkTS Compiler Error: Object literal must correspond to some explicitly declared class or interface")
    @Expect(pickFirstErrorOf(errs).contains("ArkTS Compiler Error"), true)
    // 带码的行仍最优先
    let errs2 = ArrayList<String>()
    errs2.add("> hvigor ERROR: ArkTS Compiler Error: Object literal...")
    errs2.add("ERROR: 11014003 Init keystore failed")
    @Expect(pickFirstErrorOf(errs2), "ERROR: 11014003 Init keystore failed")
}

@Test
public func testHvigorErrorCodeOf(): Unit {
    @Expect(hvigorErrorCodeOf("ERROR: 11014003 Init keystore failed"), "11014003")
    @Expect(hvigorErrorCodeOf("> hvigor ERROR: 00303074 Configuration Error"), "00303074")
    @Expect(hvigorErrorCodeOf("error: could not compile note-gen due to 8 previous errors"), "")
    // 太短的数字不算错误码（避免把行号/毫秒当码）
    @Expect(hvigorErrorCodeOf("hvigor BUILD FAILED in 4 s 458 ms"), "")
    // 出错行里同时有多个数字时取**第一个** 6 位以上
    @Expect(hvigorErrorCodeOf("12-08 20:53:46.524 ERROR: 11014003 Init keystore failed"), "11014003")
}

/*
 * 0.39.51：命令行输出解码必须**永不抛异常**。
 *
 * 事故现场（2026-11-01 20:42，juCang）：agent 跑 `t2h:hap` →
 * `IllegalArgumentException: Invalid utf8 byte sequence` → 落档写成「HAP 0 字节」，
 * 整条迁移停住。根因是 `stripAnsi` 里逐字节 `String.fromUtf8([bytes[i]])`：
 * 中文/GBK 的一个字节本身不是合法 UTF-8。
 */

@Test
public func testLenientUtf8KeepsValidTextIntact(): Unit {
    // ASCII 与合法中文都原样保留（别把好数据也改坏）
    @Assert(lenientUtf8("hello".toArray()), "hello")
    @Assert(lenientUtf8("中文测试".toArray()), "中文测试")
    @Assert(lenientUtf8("编译成功 BUILD SUCCESSFUL".toArray()), "编译成功 BUILD SUCCESSFUL")
    @Assert(lenientUtf8(Array<Byte>()), "")
}

@Test
public func testLenientUtf8ReplacesInvalidBytes(): Unit {
    // 单个 0xFF：非法首字节 → '?'（以前这里直接抛 IllegalArgumentException）
    let one: Array<Byte> = [UInt8(255)]
    @Assert(lenientUtf8(one), "?")
    // GBK 的「中」= D6 D0：两个字节都不是合法 UTF-8 起点 → 两个 '?'
    let gbk: Array<Byte> = [UInt8(214), UInt8(208)]
    @Assert(lenientUtf8(gbk), "??")
    // 合法三字节序列被中间一个坏字节破坏：E4 FF AD → "???"
    var broken = "中".toArray()
    broken[1] = UInt8(255)
    @Assert(lenientUtf8(broken), "???")
    // 截断（只剩前两字节）：不会越界，也不会抛
    var trunc = "中".toArray()
    let cut: Array<Byte> = [trunc[0], trunc[1]]
    @Assert(lenientUtf8(cut), "??")
}

@Test
public func testStripAnsiSurvivesChineseAndGbk(): Unit {
    // hvigor 带色输出里混中文：剥掉 ESC 序列后中文必须原样留下
    let esc32 = String.fromUtf8([UInt8(27), UInt8(91), UInt8(51), UInt8(50), UInt8(109)])   // ESC[32m
    let esc0 = String.fromUtf8([UInt8(27), UInt8(91), UInt8(51), UInt8(57), UInt8(109)])    // ESC[39m
    let colored = esc32 + "编译成功" + esc0
    @Assert(stripAnsi(colored), "编译成功")
    // 纯 ASCII 也照旧
    @Assert(stripAnsi(esc32 + "BUILD SUCCESSFUL" + esc0), "BUILD SUCCESSFUL")
    // 没有转义时原样返回
    @Assert(stripAnsi("普通一行"), "普通一行")
    @Assert(stripAnsi(""), "")
}

@Test
public func testOhpmLauncherOf(): Unit {
    // 0.39.91 复现：Windows 上直接跑 ohpm.bat 必失败（CreateProcess 不能直启 .bat），
    // 现场报 `Created process failed … The system cannot find the file specified.`。
    // 所以 Windows 只要有 node + pm-cli.js 就必须走 node，不许回落 .bat。
    @Assert(ohpmLauncherOf(true, true, true, true), "node")
    // Windows 缺 node/cli-js 时才回落 .bat（至少别静默不做事）
    @Assert(ohpmLauncherOf(true, false, false, true), "bat")
    @Assert(ohpmLauncherOf(true, true, false, true), "bat")
    // Windows 三样都缺 → 空串，调用方如实报"缺 ohpm"
    @Assert(ohpmLauncherOf(true, false, false, false), "")
    // POSIX 上 .bat 正常，优先 .bat；没有 .bat 才用 node
    @Assert(ohpmLauncherOf(false, true, true, true), "bat")
    @Assert(ohpmLauncherOf(false, true, true, false), "node")
    @Assert(ohpmLauncherOf(false, false, false, false), "")
}

/*
 * 0.39.163：Windows 没开开发者模式时，ohpm 建符号链接会被拒（EPERM），
 * 而旧代码只把退出码写成 `built=false / errorCount=0`，真因一个字都没有。
 * 现场原文取自 HuLa 2026-12-01 的 `.lingqu/hap/HuLa.log`。
 */
let OHPM_SYMLINK_ERR = "ohpm ERROR: Run install command failed \n" +
    "Error: 00625004 SymLink Dir Failed\n" +
    "Error Message: Link C:\\w\\oh_modules\\.ohpm\\oh_modules\\@ohos\\hamock to C:\\w\\x failed. " +
    "error: Error: 00613002 Mkdir Error. Error Message: Error while trying to symlink ... " +
    "code: EPERM, details: EPERM: operation not permitted, symlink 'C:\\w\\a' -> 'C:\\w\\b'..\n"

@Test
public func testOhpmInstallFallsBackToNoLink(): Unit {
    // 默认：`--all`（安装全部模块依赖），不带 --no-link
    let base = ohpmInstallArgsOf(false)
    @Expect(base.size, 2)
    @Assert(base[1], "--all")
    // Windows 无开发者模式：用复制代替符号链接
    let copy = ohpmInstallArgsOf(true)
    @Expect(copy.size, 3)
    @Assert(copy[2], "--no-link")
    // 认得出"符号链接被拒"这一类，才敢自动重试
    @Expect(symlinkDeniedOf(OHPM_SYMLINK_ERR), true)
    @Expect(symlinkDeniedOf("ohpm ERROR: 00625003 Network Error"), false)
    @Expect(symlinkDeniedOf(""), false)
    // 反向：普通联网失败不该被判成 symlink（否则会白跑一遍 --no-link）
    @Expect(symlinkDeniedOf("Error: network unreachable"), false)
}

@Test
public func testOhpmFailureReasonPicksActionableLine(): Unit {
    // 必须挑到 EPERM/symlink 那一行，而不是泛泛的 "Run install command failed"
    let why = ohpmFailureReasonOf(OHPM_SYMLINK_ERR, "", false)
    @Expect(why.indexOf("EPERM").isSome(), true)
    @Expect(why.indexOf("permitted").isSome(), true)
    // 用过 --no-link 仍失败时要标出来，否则人会以为是第一次就挂了
    let why2 = ohpmFailureReasonOf(OHPM_SYMLINK_ERR, "", true)
    @Expect(why2.indexOf("--no-link").isSome(), true)
    // 没有 symlink 线索时退回 ERROR 行
    let why3 = ohpmFailureReasonOf("ohpm ERROR: 00625003 Network Error\n", "", false)
    @Expect(why3.indexOf("Network Error").isSome(), true)
    @Expect(why3.indexOf("--no-link").isSome(), false)
    // 完全没有错误行时也得给一句可行动的话（别回空串）
    let why4 = ohpmFailureReasonOf("", "", false)
    @Expect(why4.size > 0, true)
    // 超长行要截断（cyg 现场单行 600+ 字符，整段塞进落档会把原因埋掉）
    var longLine = "Error: "
    for (i in 0..400) {
        longLine += "x"
    }
    let why5 = ohpmFailureReasonOf(longLine, "", false)
    @Expect(why5.size <= 300, true)
    // #28：超长中文错误行截断不能切在 UTF-8 字符中间抛异常
    var longZh = "Error: "
    for (_ in 0..120) {
        longZh += "中"
    }
    let whyZh = ohpmFailureReasonOf(longZh, "", false)
    @Expect(whyZh.size > 0, true)
}

@Test
public func testUtf8PrefixAndTailKeepCharBoundaries(): Unit {
    let zh = "中文截断测试中文"
    @Assert(utf8PrefixOf(zh, 5), "中")
    @Assert(utf8PrefixOf(zh, 6), "中文")
    @Assert(utf8PrefixOf(zh, 0), "")
    @Assert(utf8PrefixOf("abc", 10), "abc")
    @Assert(utf8TailOf(zh, 5), "文")
    @Assert(utf8TailOf(zh, 6), "中文")
    @Assert(utf8TailOf(zh, 0), "")
    @Assert(utf8TailOf("abc", 10), "abc")
}
