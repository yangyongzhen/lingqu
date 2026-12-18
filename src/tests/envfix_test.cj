package lingqu.tests

import std.fs.*
import lingqu.compiler.*

/*
 * 0.39.126（R-2 环境关）单测：修 `.cargo/config.toml` 的两类必然挡路项。
 *
 * 起因：三个未归纳样本的交叉编译首个失败点**全是环境**（不是 crate）——
 * cc-switch 的 `.cargo/config.toml` 写死过期 SDK `HarmonyOS-NEXT-DB6`（目录不存在），
 * tauri-mqtt 的 `ring` 因缺 target CC 拿宿主 cc。这两条不修，R-2 的 crate 级分母永远是 1。
 */

@Test
public func testQuotedValueAndTail(): Unit {
    // 只认引号内的值；单引号/无引号一律不认（避免把注释里的路径当配置）
    @Expect(quotedValueOf("linker = \"D:/oh/x/llvm/bin/clang\""), "D:/oh/x/llvm/bin/clang")
    @Expect(quotedValueOf("linker = D:/oh/x"), "")
    // 尾巴只认 SDK 里那几个固定位置
    @Expect(sdkTailOf("C:/a/sdk/HarmonyOS-NEXT-DB6/openharmony/native/llvm/bin/clang"), "llvm/bin/clang")
    @Expect(sdkTailOf("C:/a/sdk/x/sysroot"), "sysroot")
    @Expect(sdkTailOf("C:/a/sdk/x/native/llvm/bin/llvm-ar"), "llvm/bin/llvm-ar")
    // 认不出就不动（别把普通路径误当 SDK 路径改坏）
    @Expect(sdkTailOf("C:/users/me/project"), "")
}

@Test
public func testRewriteStaleSdkLine(): Unit {
    let ndk = "D:/oh/DevEcoStudio/sdk/default/openharmony/native"
    // 过期 SDK → 按 NDK 重写同一尾巴，行内其它内容保持不变
    @Expect(rewriteStaleSdkLineOf("linker = \"C:/old/HarmonyOS-NEXT-DB6/openharmony/native/llvm/bin/clang\"", ndk),
        "linker = \"D:/oh/DevEcoStudio/sdk/default/openharmony/native/llvm/bin/clang\"")
    // 已经在 ndk 下 → 原样
    let same = "ar = \"D:/oh/DevEcoStudio/sdk/default/openharmony/native/llvm/bin/llvm-ar\""
    @Expect(rewriteStaleSdkLineOf(same, ndk), same)
    // 认不出尾巴 / 空 NDK → 原样（宁可不改，也不猜）
    @Expect(rewriteStaleSdkLineOf("x = \"C:/foo/bar\"", ndk), "x = \"C:/foo/bar\"")
    @Expect(rewriteStaleSdkLineOf("linker = \"C:/old/native/llvm/bin/clang\"", ""), "linker = \"C:/old/native/llvm/bin/clang\"")
}

@Test
public func testHasCDep(): Unit {
    @Expect(hasCDepOf("[[package]]\nname = \"ring\"\nversion = \"0.17.14\""), true)
    @Expect(hasCDepOf("[[package]]\nname = \"libdbus-sys\""), true)
    @Expect(hasCDepOf("[[package]]\nname = \"glib-sys\""), true)
    // 纯 Rust 依赖树不该被判成"要 CC"（否则会白改工程配置）
    @Expect(hasCDepOf("[[package]]\nname = \"serde\"\nname = \"tokio\""), false)
}

@Test
public func testMergeTargetCcEnvIntoExistingEnvSection(): Unit {
    // #1：已有 [env] 段（含 OHOS_NDK_HOME）但缺 CC 键——只能在该段内补齐，绝不能再出现第二个 [env] 表
    let old = "[env]\nOHOS_NDK_HOME = \"D:/oh\"\n\n[target.aarch64-unknown-linux-ohos]\nlinker = \"x\"\n"
    let merged = mergeTargetCcEnvTextOf(old, "D:/ndk")
    var envHeaders: Int64 = 0
    for (ln in merged.split("\n")) {
        if (ln.trimAscii() == "[env]") {
            envHeaders += 1
        }
    }
    @Expect(envHeaders, 1)
    @Assert(merged.contains("CC_aarch64_unknown_linux_ohos = \"D:/ndk/llvm/bin/clang\""), true)
    @Assert(merged.contains("AR_aarch64_unknown_linux_ohos"), true)
    @Assert(merged.contains("CFLAGS_aarch64_unknown_linux_ohos"), true)
    @Assert(merged.contains("[target.aarch64-unknown-linux-ohos]"), true)
    // 已有 OHOS_NDK_HOME 不重复加
    var ndkHits: Int64 = 0
    for (ln in merged.split("\n")) {
        if (ln.trimAscii().startsWith("OHOS_NDK_HOME")) {
            ndkHits += 1
        }
    }
    @Expect(ndkHits, 1)
    // 幂等：再合一次文本不变
    @Expect(mergeTargetCcEnvTextOf(merged, "D:/ndk"), merged)
    // 没有 [env] 段：追加带表头的完整段
    let fresh = mergeTargetCcEnvTextOf("[build]\ntarget = \"a\"\n", "D:/ndk")
    @Assert(fresh.contains("[env]"), true)
    @Assert(fresh.contains("CC_aarch64_unknown_linux_ohos"), true)
}

@Test
public func testFixStaleCargoConfigIgnoresSysrootFlagName(): Unit {
    // #2：`link-arg=--sysroot=D:/old/sdk/sysroot` 里的参数名 `--sysroot` 不是路径，不许报成过期项
    let dir = "/tmp/lingqu-envfix-probe"
    try {
        if (!exists(Path(dir))) {
            Directory.create(Path(dir), recursive: true)
        }
        File.writeTo("${dir}/config.toml",
            "rustflags = [\"-C\", \"link-arg=--sysroot=D:/old/sdk/sysroot\"]\n".toArray())
    } catch (e: Exception) {
        return
    }
    let fixes = fixStaleCargoConfigOf("${dir}/config.toml", "D:/new/ndk")
    var bad = false
    var good = false
    for (f in fixes) {
        if (f.contains("--sysroot")) {
            bad = true
        }
        if (f.contains("D:/old/sdk/sysroot")) {
            good = true
        }
    }
    @Expect(bad, false)
    @Expect(good, true)
}
