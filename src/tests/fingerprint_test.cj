package lingqu.tests

import std.collection.*
import std.fs.*
import lingqu.compiler.*
import lingqu.port.*

/*
 * T5-2 单测：前端指纹校验（`.so` 内嵌 AssetKey ↔ `dist/`）——纯函数，D-009。
 *
 * 口径来自真实取值：从 habit-tree @ ohos 的 libgrove_lib.so 里扫到
 *   assets/index-BbUz51cz.css / assets/ui-BQiP9gYH.js / assets/index-CNGJtM_T.js
 * 与 dist/assets/ 三个文件名逐字吻合。sample 里额外混了若干噪声，验解析的收敛性。
 */

func sampleKeysBytes(): Array<UInt8> {
    return File.readFrom("samples/evidence/so-assetkeys.sample.txt")
}

@Test
public func testExtractAssetKeysFromBinary(): Unit {
    let keys = extractAssetKeys(sampleKeysBytes())
    // 三个真实 key 都扫到
    @Assert(keys.contains("assets/index-BbUz51cz.css"), true)
    @Assert(keys.contains("assets/ui-BQiP9gYH.js"), true)
    @Assert(keys.contains("assets/index-CNGJtM_T.js"), true)
    // 重复出现的只留一份（去重）
    var oldCount: Int64 = 0
    for (k in keys) {
        if (k == "assets/index-OLD.js") {
            oldCount += 1
        }
    }
    @Assert(oldCount, 1)
    // 裸 "assets/"（后面跟中文括号）不产生空 key，也不产生非法 key
    for (k in keys) {
        @Assert(k.startsWith("assets/"), true)
        @Assert(k.size > 8, true)
    }
}

@Test
public func testExtractAssetKeysEdgeCases(): Unit {
    // 空输入 / 比 marker 还短的输入 → 空结果，不炸
    let empty = ArrayList<UInt8>()
    @Assert(extractAssetKeys(empty.toArray()).size, 0)
    // 只有 marker、没有合法 key
    @Assert(extractAssetKeys("assets/".toArray()).size, 0)
    // 非法扩展名不算前端资源
    @Assert(extractAssetKeys("assets/foo.rs".toArray()).size, 0)
    // 任意二进制噪声不炸（含 0x00 / 0xFF）
    let noise: Array<UInt8> = [0, 255, 65, 47, 0, 66, 200, 47]
    @Assert(extractAssetKeys(noise).size, 0)
}

/*
 * 0.39.136 复现（dbx 真机前的实测，2026-11-22）：
 * `.so` 里的前端 key 是合并字符串池里的裸字节，**相邻两条之间常常没有 NUL**。
 * 旧口径「整段必须以扩展名结尾」在两个方向上同时判错：
 *   · 粘连 → 造出一条假 key（它对不上 dist/ ⇒ 假 stale）
 *   · 段尾粘字 → 整段被丢（真 key 报不进来 ⇒ 假 missing）
 * 结果闸把"编好且前端确实在里面"报成"没重编"，现场 5 假 stale + 20 假 missing。
 */
@Test
public func testExtractAssetKeysFromGluedRun(): Unit {
    // 两条 key 紧贴、中间没有分隔字节：必须拆成两条，不许粘成一条
    let glued = "\u{0}assets/file-archive-7IrrNgg0.js/assets/InlineLayout-zJ3RDz_0.js\u{0}".toArray()
    let keys = extractAssetKeys(glued)
    @Assert(keys.size, 2)
    @Assert(keys.contains("assets/file-archive-7IrrNgg0.js"), true)
    @Assert(keys.contains("assets/InlineLayout-zJ3RDz_0.js"), true)
    // 三条粘连（现场形态）
    let three = "\u{0}assets/a.js/assets/b.css/assets/c.js\u{0}".toArray()
    let k3 = extractAssetKeys(three)
    @Assert(k3.size, 3)
    @Assert(k3.contains("assets/b.css"), true)
}

@Test
public func testExtractAssetKeysWithTrailingText(): Unit {
    // 键后面紧跟别处的正文（没有分隔）：按扩展名截断，别把正文吃进 key
    let data = "\u{0}assets/AiAssistant-DX7JQepR.cssInvalid line ending\u{0}".toArray()
    let keys = extractAssetKeys(data)
    @Assert(keys.size, 1)
    @Assert(keys[0], "assets/AiAssistant-DX7JQepR.css")
    // 同名扩展名有长短两种时不许截短（.woff2 不能被当成 .woff 后截断）
    let woff = "\u{0}assets/font-DDD.woff2assertion\u{0}".toArray()
    let k2 = extractAssetKeys(woff)
    @Assert(k2.size, 1)
    @Assert(k2[0], "assets/font-DDD.woff2")
}

@Test
public func testCompareAssetsAllMatched(): Unit {
    let embedded = ArrayList<String>()
    embedded.add("assets/index-AAA.js")
    embedded.add("assets/style-BBB.css")
    let dist = ArrayList<String>()
    dist.add("assets/index-AAA.js")
    dist.add("assets/style-BBB.css")
    let d = compareAssetKeys(embedded, dist)
    @Assert(d.matched.size, 2)
    @Assert(d.staleInSo.size, 0)
    @Assert(d.missingInSo.size, 0)
    @Assert(d.ok(), true)
}

@Test
public func testCompareAssetsDetectsStaleSo(): Unit {
    // 核心场景：改了前端、dist 已更新，但 .so 还是旧的
    //   .so 里记 index-OLD.js（磁盘上没了）→ staleInSo
    //   dist 里是 index-NEW.js（.so 里没有）→ missingInSo
    let embedded = ArrayList<String>()
    embedded.add("assets/index-OLD.js")
    let dist = ArrayList<String>()
    dist.add("assets/index-NEW.js")
    let d = compareAssetKeys(embedded, dist)
    @Assert(d.ok(), false)
    @Assert(d.staleInSo.size, 1)
    @Assert(d.staleInSo[0], "assets/index-OLD.js")
    @Assert(d.missingInSo.size, 1)
    @Assert(d.missingInSo[0], "assets/index-NEW.js")
}

@Test
public func testAssetFingerprintGate(): Unit {
    // 干净：两边一致 → 通过（distCount 是 0.39.224 新增的"有没有东西可比"）
    @Assert(checkAssetFingerprintGate(3, 0, 0, 3).passed, true)
    // 0.39.224：dist/ 里一条产物都没有 ⇒ 这次比对等于没测 ⇒ 不许通过，且要直指"编译时 dist 不存在"
    let noDist = checkAssetFingerprintGate(0, 0, 0, 0)
    @Assert(noDist.passed, false)
    @Assert(noDist.failures[0].contains("编译时 dist 还不存在"), true)
    // .so 里压根没有前端资源（frontendDist 没配 / 纯 Rust 库）→ 失败并说清原因
    let none = checkAssetFingerprintGate(3, 0, 0, 0)
    @Assert(none.passed, false)
    @Assert(none.failures[0].contains("没有内嵌前端资源"), true)
    // 旧 .so（stale）→ 失败，文案要能直接指导动作（重编）
    let stale = checkAssetFingerprintGate(3, 1, 0, 3)
    @Assert(stale.passed, false)
    @Assert(stale.failures[0].contains("重编"), true)
    // 新 dist 没打包（missing）→ 失败
    let missing = checkAssetFingerprintGate(3, 0, 2, 3)
    @Assert(missing.passed, false)
    @Assert(missing.failures[0].contains("dist/"), true)
}

/** 0.39.224：`AssetDiff.ok()` 不许在"没东西可比"时报 true（假绿，实测把 agent 带偏过） */
@Test
public func testAssetDiffOkRequiresDistSide(): Unit {
    let empty = AssetDiff()
    @Assert(empty.ok(), false)
    let noDist = compareAssetKeys(ArrayList<String>(), ArrayList<String>())
    @Assert(noDist.distCount, 0)
    @Assert(noDist.ok(), false)
    // 有 dist、两边一致 → 才是真通过
    let dist = ArrayList<String>()
    dist.add("assets/index-A.js")
    let same = compareAssetKeys(dist, dist)
    @Assert(same.distCount, 1)
    @Assert(same.ok(), true)
}

/*
 * 0.39.91 复现：**flat 布局**（tauri 原生嵌入）曾把闸判成假红。
 *
 * 现场（rust-music-3，2026-11-08）：`tauri.conf.json` 的 `frontendDist` 是 `ui`，
 * `ui/` 下只有一个 `index.html`；`.so` 里明明白白嵌着 `index.html` / `/index.html`，
 * 但旧口径两处都只认 `assets/` 前缀 ⇒ 抽出 0 个键 ⇒ 闸报「.so 里没有内嵌前端资源」，
 * 三次构建全红、agent 只能自己绕。
 *
 * 判据改成先定布局：assets/ 有产物走老口径；没有 assets/ 但有入口文件（index.html
 * 这类）就走「存在性」比对。**因为 .so 里没有可枚举的键前缀，只能问"这个键在不在里面"。**
 */
@Test
public func testAssetLayoutOfFlatDist(): Unit {
    let assets = ArrayList<String>()
    assets.add("assets/index-AAA.js")
    let empty = ArrayList<String>()
    // dist 里有 assets/ → 老口径
    @Assert(assetLayoutOf(assets, empty), "assets")
    // dist 里只有入口文件 → 新口径（现场就是这一格）
    let entries = ArrayList<String>()
    entries.add("index.html")
    @Assert(assetLayoutOf(empty, entries), "entry")
    // 两边都没有 → 没前端资源（闸该红，但要说清是"没有"而不是"旧了"）
    @Assert(assetLayoutOf(empty, empty), "none")
}

@Test
public func testDistEntryKeysOfFlatDist(): Unit {
    let dir = ".lingqu/tmp-test-flat"
    try {
        if (!exists(Path(dir))) {
            Directory.create(Path(dir))
        }
        File.writeTo("${dir}/index.html", "<html><body>hi</body></html>".toArray())
        // 非前端文件不该算入口
        File.writeTo("${dir}/README.md", "#x".toArray())
    } catch (e: Exception) {
        return // 目录不可写则跳过，不造假
    }
    let keys = distEntryKeysOf(dir)
    @Assert(keys.size, 1)
    @Assert(keys[0], "index.html")
    // assets/ 口径下这个 dist 一个键都没有 —— 正是假红的来源
    @Assert(distAssetKeysOf(dir).size, 0)
    // 不存在的目录 → 空，而不是抛异常
    @Assert(distEntryKeysOf("${dir}/nonexistent").size, 0)
}

@Test
public func testCompareEntryKeysPresence(): Unit {
    // `.so` 里含 index.html（现场取值：index.html / /index.html 各 5 处）
    let soBytes = "\u{0}index.html\u{0}/index.html\u{0}ui/index.html".toArray()
    let entries = ArrayList<String>()
    entries.add("index.html")
    let d = compareEntryKeys(soBytes, entries)
    @Assert(d.matched.size, 1)
    @Assert(d.missingInSo.size, 0)
    @Assert(d.staleInSo.size, 0)
    @Assert(d.ok(), true)
    // 键不在 .so 里 → 记为 missingInSo（真机上跑的是旧 .so 或压根没打包）
    let absent = compareEntryKeys("nothing here".toArray(), entries)
    @Assert(absent.matched.size, 0)
    @Assert(absent.missingInSo.size, 1)
    @Assert(absent.missingInSo[0], "index.html")
    @Assert(absent.ok(), false)
    // 有匹配时闸通过（embedded 数按"命中的入口"算）
    @Assert(checkAssetFingerprintGate(d.distCount, Int64(d.staleInSo.size),
        Int64(d.missingInSo.size), Int64(d.matched.size)).passed, true)
}

@Test
public func testDistAssetKeysOfRealDist(): Unit {
    // 用真实样本的 dist 目录（samples 里没有 dist，走临时目录 fixture）
    let dir = ".lingqu/tmp-test-dist"
    try {
        if (!exists(Path(dir))) {
            Directory.create(Path(dir))
        }
        if (!exists(Path("${dir}/assets"))) {
            Directory.create(Path("${dir}/assets"))
        }
        File.writeTo("${dir}/index.html", "<html></html>".toArray())
        File.writeTo("${dir}/assets/index-AAA.js", "//x".toArray())
        File.writeTo("${dir}/assets/style-BBB.css", "/*x*/".toArray())
    } catch (e: Exception) {
        return // 目录不可写则跳过，不造假
    }
    let keys = distAssetKeysOf(dir)
    // 只收 assets/ 下的资源；dist/index.html 不是 AssetKey
    @Assert(keys.size, 2)
    @Assert(keys.contains("assets/index-AAA.js"), true)
    @Assert(keys.contains("assets/style-BBB.css"), true)
    // 不存在的目录 → 空，而不是抛异常
    @Assert(distAssetKeysOf("${dir}/nonexistent").size, 0)
}

/*
 * 0.39.166：HuLa 实测——前端落在 `dist/static/js/…`（302 个文件），`assets/` 下只有 3 个 worker。
 * 旧口径两侧都只认 `assets/` 前缀 ⇒ 闸门只比了 3 个键就 `passed=true`，其余文件整片漏出比对。
 * 下面三条把"前缀由 dist 顶层目录推、且抽取认多个前缀"钉住。
 */
@Test
public func testAssetMarkersOfDistinctTopDirs(): Unit {
    let keys = ArrayList<String>()
    keys.add("assets/index-AAA.js")
    keys.add("assets/style-BBB.css")
    keys.add("static/js/app-CCC.js")
    keys.add("index.html")
    let markers = assetMarkersOf(keys)
    // 去重保序，且入口文件（无 `/`）不产生前缀
    @Assert(markers.size, 2)
    @Assert(markers.contains("assets/"), true)
    @Assert(markers.contains("static/"), true)
    // 空集合 → 空前缀集（调用方据此不抽键，而不是退化成"全都通过"）
    @Assert(assetMarkersOf(ArrayList<String>()).size, 0)
}

@Test
public func testExtractAssetKeysWithMultipleMarkers(): Unit {
    let raw = "xxstatic/js/app-AAA.js/assets/x-BBB.csszz".toArray()
    let markers = ArrayList<String>()
    markers.add("assets/")
    markers.add("static/")
    let keys = extractAssetKeysWith(raw, markers)
    @Assert(keys.contains("static/js/app-AAA.js"), true)
    @Assert(keys.contains("assets/x-BBB.css"), true)
    // 没有前缀集时一条都不抽（不许"没给前缀就当成全通过"）
    @Assert(extractAssetKeysWith(raw, ArrayList<String>()).size, 0)
}

@Test
public func testDistAssetKeysOfStaticLayout(): Unit {
    let dir = ".lingqu/tmp-test-dist-static"
    try {
        if (!exists(Path("${dir}/static/js"))) {
            Directory.create(Path("${dir}/static/js"), recursive: true)
        }
        File.writeTo("${dir}/index.html", "<html></html>".toArray())
        File.writeTo("${dir}/static/js/app-AAA.js", "//x".toArray())
    } catch (e: Exception) {
        let _ = e
        return // 目录不可写则跳过，不造假
    }
    let keys = distAssetKeysOf(dir)
    // `static/` 下的资源要进集合；dist 根上的入口文件不进
    @Assert(keys.contains("static/js/app-AAA.js"), true)
    @Assert(keys.contains("index.html"), false)
    @Assert(assetMarkersOf(keys).contains("static/"), true)
}
