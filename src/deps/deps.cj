package lingqu.deps

import std.collection.*
import std.env.*
import std.fs.*
import std.process.*
import stdx.encoding.json.*
import lingqu.scanner.*

/*
 * t2h:deps —— Cargo 依赖树 OHOS 兼容性扫描（P3，路线图 T3-1～T3-4）
 *
 * 数据源（0.39.205 起）：**目标图** `cargo tree --target aarch64-unknown-linux-ohos`
 * 优先——它才是"这次真的会被编译"的集合；`src-tauri/Cargo.lock`（全平台合并视图）
 * 只作兜底，并把"用的是哪张图"写进落档 `graph{source,note,...}`。
 *
 * 为什么换（R-2 压测结论）：lockfile 里既有被 cfg 门控在桌面段的依赖，也有被
 * `R2-PORT-018/020/025` 移出 OHOS 的依赖 ⇒ 预测"不可用"而真实编译永不失败
 * （juCang 的 12 条就这么来的）。口径不改，"预测 vs 编译"没法比。
 *
 * 分层：解析（`parseCargoTree` / `parseCargoLock`）是纯函数进单测（D-009）；
 * `cargoTreeGraphOf` 跑子进程，单测不碰它（不造假绿）。
 *
 * 分档三值域（路线图 P3：可用 / 需 patch / 不可用）：
 *   可用   —— 直接编译可用，或"有条件可用"（evidence 写清条件）
 *   需patch —— 必须换 OHOS fork（alternative 给 git rev）
 *   不可用 —— 目标平台排除，给替代方案（降级/换库）
 * 每条判定都带 rule + evidence（出口判据 2）；**没有"未知"档**——
 * 表里没有的 crate 默认"可用"，evidence 标明"默认直编，待真机验证"，
 * 避免"把没把握的都标危险"造成的误报（P3 出口判据 1 要与真实编译失败对照）。
 *
 * 规则库来源（不凭空编，全部有实测出处）：
 *   · habit-tree @ ohos 分支 `src-tauri/Cargo.toml`（patch 段 + 版本钉注释）
 *   · cc-switch-harmonyos @ main `src-tauri/Cargo.toml`（reqwest rustls / dirs / tray-icon）
 *   · habit-tree `docs/鸿蒙移植改动说明.md`（dirs::data_dir() 在 OHOS 返回 None）
 */

// ===== 分档三值域 =====
public let D_OK = "可用"
public let D_PATCH = "需patch"
public let D_NO = "不可用"

// ===== 依赖项 =====
public class DepItem {
    public var name: String
    public var version: String
    public var verdict: String = D_OK
    public var rule: String = "R2-DEPS-000"
    public var evidence: String = ""
    public var alternative: String = ""

    public init(name: String, version: String) {
        this.name = name
        this.version = version
    }

    public func decide(verdict: String, rule: String, evidence: String, alternative: String): Unit {
        this.verdict = verdict
        this.rule = rule
        this.evidence = evidence
        this.alternative = alternative
    }

    public func toJson(): JsonObject {
        var o = JsonObject()
        o.put("name", JsonString(this.name))
        o.put("version", JsonString(this.version))
        o.put("verdict", JsonString(this.verdict))
        o.put("rule", JsonString(this.rule))
        o.put("evidence", JsonString(this.evidence))
        o.put("alternative", JsonString(this.alternative))
        return o
    }
}

/** `indexOf` 的平替：找不到返回 -1，调用侧直接比下标（本库 indexOf 返回 Option） */
func indexOfOr(text: String, ch: String): Int64 {
    match (text.indexOf(ch)) {
        case Some(i) => return i
        case None => return -1
    }
}

/** 取 TOML 行里第一个双引号字面量（`name = "serde"` → `serde`）；没有返回空串 */
public func quotedValue(line: String): String {
    let start = indexOfOr(line, "\"")
    if (start < 0) {
        return ""
    }
    let rest = line[(start + 1)..]
    let end = indexOfOr(rest, "\"")
    if (end < 0) {
        return ""
    }
    return rest[0..end]
}

/**
 * 解析 Cargo.lock（v3/v4）：按 `[[package]]` 块取 name/version。
 * 已知坑：同块里 name 在前 version 在后；块外（[metadata] 段）不收。
 */
public func parseCargoLock(text: String): ArrayList<DepItem> {
    let items = ArrayList<DepItem>()
    var curName = ""
    var curVersion = ""
    var inPackage = false
    let lines = text.split("\n", -1)
    for (raw in lines) {
        let t = raw.trimAscii()
        if (t.startsWith("[[")) {
            // 开新块：把上一块收掉
            if (curName != "") {
                items.add(DepItem(curName, curVersion))
            }
            curName = ""
            curVersion = ""
            inPackage = t.startsWith("[[package]]")
            continue
        }
        if (t.startsWith("[")) {
            // 单方括号表头（如 `[metadata]`）不是 package 块：先收掉上一包并退出，
            // 否则后面的 name/version 会覆盖最后一个依赖（#31）
            if (curName != "") {
                items.add(DepItem(curName, curVersion))
            }
            curName = ""
            curVersion = ""
            inPackage = false
            continue
        }
        if (t.startsWith("#") || t.startsWith("//")) {
            continue
        }
        if (inPackage && isLockKeyLineOf(t, "name")) {
            curName = quotedValue(t)
            continue
        }
        if (inPackage && isLockKeyLineOf(t, "version")) {
            curVersion = quotedValue(t)
            continue
        }
    }
    if (curName != "") {
        items.add(DepItem(curName, curVersion))
    }
    return items
}

/** 纯函数：这一行是否是 `key = ...` / `key=...` 形式的 TOML 键（键名精确匹配，`names` 不算 `name`） */
func isLockKeyLineOf(t: String, key: String): Bool {
    if (!t.startsWith(key)) {
        return false
    }
    let bytes = t.toArray()
    var i = key.size
    while (i < Int64(bytes.size) && (bytes[i] == 32u8 || bytes[i] == 9u8)) {
        i += 1
    }
    return i < Int64(bytes.size) && bytes[i] == 61u8
}

// ===== 目标图（0.39.205）=====

/** 交叉编译目标；必须与 `t2h:build` 的默认 target 一致，否则比的是两张图 */
public let DEP_TARGET_TRIPLE = "aarch64-unknown-linux-ohos"

/** 落档 `graph.source` 的两种取值 */
public let G_TARGET_GRAPH = "target-graph"
public let G_CARGO_LOCK = "cargo-lock"

/**
 * 解析 `cargo tree --prefix none` 的文本（纯函数，可单测）。
 *
 * 行形态：`tauri v2.1.1 (/path)`、`serde v1.0.0`、`foo v0.1.0 (proc-macro)`。
 * 只认前两个非空 token，且第二个必须形如 `v<数字>`——cargo 的提示行
 * （`warning:` / `error:` / `note:` …）与段头因此天然被排除。
 */
public func parseCargoTree(text: String): ArrayList<DepItem> {
    let items = ArrayList<DepItem>()
    for (raw in text.split("\n", -1)) {
        let line = raw.trimAscii()
        if (line.size == 0) {
            continue
        }
        let (name, verTok) = firstTwoTokensOf(line)
        if (name.size == 0 || !isCargoVersionToken(verTok)) {
            continue
        }
        items.add(DepItem(name, verTok[1..]))
    }
    return items
}

/** 取一行里前两个非空空白分隔 token（没有就给空串） */
func firstTwoTokensOf(line: String): (String, String) {
    var a = ""
    var b = ""
    for (raw in line.split(" ", -1)) {
        let t = raw.trimAscii()
        if (t.size == 0) {
            continue
        }
        if (a.size == 0) {
            a = t
            continue
        }
        if (b.size == 0) {
            b = t
        }
    }
    return (a, b)
}

/** `v1.2.3` 形态才算版本 token（`(*)` / `(proc-macro)` 一律不算） */
func isCargoVersionToken(t: String): Bool {
    if (t.size < 2) {
        return false
    }
    let bs = t.toArray()
    if (bs[0] != 118) { // 'v'
        return false
    }
    return bs[1] >= 48 && bs[1] <= 57
}

/** `src-tauri/Cargo.toml` 优先，退回工程根；都没有给空串 */
public func depManifestOf(projectDir: String): String {
    let nested = projectDir + "/src-tauri/Cargo.toml"
    if (exists(Path(nested))) {
        return nested
    }
    let flat = projectDir + "/Cargo.toml"
    if (exists(Path(flat))) {
        return flat
    }
    return ""
}

/** 从 Cargo.toml 取 `[package] name`（纯函数；没有给空串） */
public func packageNameOfManifest(text: String): String {
    var inPkg = false
    for (raw in text.split("\n", -1)) {
        let t = raw.trimAscii()
        if (t.startsWith("[")) {
            inPkg = (t == "[package]")
            continue
        }
        if (!inPkg) {
            continue
        }
        if (t.startsWith("name")) {
            return quotedValue(t)
        }
    }
    return ""
}

/** 读环境变量，空值按缺省处理（与主包 envOr 同义；子包内自备一份避免跨包依赖） */
func envOrDep(name: String, fallback: String): String {
    match (getVariable(name)) {
        case Some(v) =>
            if (v.size > 0) {
                return v
            }
            return fallback
        case None => return fallback
    }
}

/** 取路径的父目录（`/` 与 `\` 都认；无分隔符给空串） */
func depParentDirOf(p: String): String {
    let bs = p.toArray()
    var i = Int64(bs.size) - 1
    while (i >= 0) {
        if (bs[i] == 47 || bs[i] == 92) {
            return p[0..i]
        }
        i -= 1
    }
    return ""
}

/** 目标图结果（子进程层：不参与单测，D-009） */
public class CargoGraphResult {
    public var items: ArrayList<DepItem> = ArrayList<DepItem>()
    public var code: Int64 = -1
    public var errorText: String = ""
    public var manifest: String = ""
    public var rootName: String = ""
    public init() {}
}

/**
 * 跑 `cargo tree --target <triple> --prefix none --edges normal,build --offline`。
 *
 * `--edges normal,build`：dev-dependencies 不参与 release 构建，别算进来。
 * `--offline`：树解析不能等网络（会卡分钟级），拉不到的依赖直接失败回落 lockfile。
 * 失败只回 `errorText`，由调用方决定是否回落——**不抛给上层**（D-013：原因要能落档）。
 */
public func cargoTreeGraphOf(manifest: String): CargoGraphResult {
    let g = CargoGraphResult()
    g.manifest = manifest
    var bin = "cargo"
    match (getVariable("LINGQU_CARGO")) {
        case Some(v) =>
            if (v.size > 0) {
                bin = v
            }
        case None => ()
    }
    let argv = [
        "tree", "--manifest-path", manifest, "--target", DEP_TARGET_TRIPLE,
        "--prefix", "none", "--edges", "normal,build", "--offline"
    ]
    try {
        let (code, out, err) = executeWithOutput(bin, argv, workingDirectory: Path(depParentDirOf(manifest)))
        g.code = code
        if (code == 0) {
            g.items = parseCargoTree(bytesTextOrEmpty(out))
            match (readTextOrNone(manifest)) {
                case Some(t) => g.rootName = packageNameOfManifest(t)
                case None => ()
            }
        } else {
            g.errorText = tailTextOf(bytesTextOrEmpty(err), 400)
        }
    } catch (e: Exception) {
        g.errorText = "${e}"
    }
    return g
}

/**
 * 把 cargo tree 的失败原因翻成一句能照做的提示（纯函数，可单测）。
 *
 * 最常见的一类不是"依赖解析失败"，而是**样本钉了本机没装的工具链**：
 * `rust-toolchain.toml` 写着 `1.88.0`，而本机只有 stable ⇒ rustup 现场联网同步
 * （`info: syncing channel updates for 1.88.0-…`），离线/受限网络下直接失败。
 * 这时回落 lockfile 是对的（不悄悄换编译器），但必须告诉人怎么补。
 */
public func cargoTreeFailHintOf(errText: String): String {
    if (errText.contains("syncing channel updates") || errText.contains("rust-toolchain")) {
        return "样本钉的 Rust 工具链本机未安装（rustup 正在联网同步）⇒ 先 rustup toolchain install <版本>，" +
            "或临时设 RUSTUP_TOOLCHAIN 指向已装版再跑"
    }
    if (errText.contains("offline") || errText.contains("failed to select a version")) {
        return "依赖未进本机 cargo 缓存且 --offline 生效 ⇒ 先联网 cargo fetch 一次再跑"
    }
    return ""
}

/** UTF-8 转文本，非法字节不抛（cargo 输出里带中文路径时不至于把整条链崩掉） */
func bytesTextOrEmpty(bytes: Array<Byte>): String {
    try {
        return String.fromUtf8(bytes)
    } catch (e: Exception) {
        return ""
    }
}

/** 取文本尾部 n 个字符（给落档留可读的报错尾巴；按字节截但断在 UTF-8 字符边界，#28） */
public func tailTextOf(text: String, n: Int64): String {
    if (n <= 0) {
        return ""
    }
    if (text.size <= n) {
        return text
    }
    let bytes = text.toArray()
    var start = Int64(bytes.size) - n
    // 起点落在续字节（10xxxxxx）上就往后挪到下一个字符首字节
    while (start < Int64(bytes.size) && ((Int64(bytes[start]) & 0xC0) == 0x80)) {
        start += 1
    }
    return text[start..]
}

/** 目标图里含根包自己（`我的应用 v0.1.0 (…)`），不是依赖，剔掉 */
public func dropRootOf(items: ArrayList<DepItem>, rootName: String): ArrayList<DepItem> {
    if (rootName.size == 0) {
        return items
    }
    let out = ArrayList<DepItem>()
    for (it in items) {
        if (it.name == rootName) {
            continue
        }
        out.add(it)
    }
    return out
}

/**
 * 提取 Cargo.toml 里 [patch.*] 段覆盖的 crate 名。
 * [patch.crates-io] 与 [patch."https://..."] 都算——fork 替换已落档。
 *
 * 0.13.1 修两个解析缺陷：
 *   ① 子表形态 `[patch.crates-io.tauri]`（键在子表里）以前会把表内的
 *      `git = "..."` / `rev = "..."` 当成 crate 名塞进结果集，可能误判"已处置"；
 *   ② 子表头的末段就是被 patch 的 crate 名，必须收进来。
 */
public func parsePatchedCrates(cargoTomlText: String): HashSet<String> {
    let patched = HashSet<String>()
    var inPatch = false
    let lines = cargoTomlText.split("\n", -1)
    for (raw in lines) {
        let t = raw.trimAscii()
        if (t.startsWith("[")) {
            // 段头切换：只有 [patch... 段才继续收键
            inPatch = t.startsWith("[patch")
            if (inPatch) {
                // 子表形态：[patch.crates-io.tauri] / [patch."url".crate]
                let crateName = crateNameOfPatchSubtable(t)
                if (crateName != "") {
                    patched.add(crateName)
                }
            }
            continue
        }
        if (!inPatch || t.startsWith("#") || t.startsWith("\"") || t.startsWith("//")) {
            continue
        }
        let eq = indexOfOr(t, "=")
        if (eq <= 0) {
            continue
        }
        let key = t[0..eq].trimAscii()
        // 只收 crate 名（含连字符/下划线/字母数字）；`git`/`rev`/`branch` 这类键
        // 是子表内的属性，不是被 patch 的 crate
        if (key != "" && !isPatchAttrKey(key)) {
            patched.add(key)
        }
    }
    return patched
}

/** 子表头 `[patch.crates-io.tauri]` → `tauri`；不是子表头返回 "" */
func crateNameOfPatchSubtable(headerLine: String): String {
    var h = headerLine
    if (h.startsWith("[")) {
        h = h[1..]
    }
    if (h.endsWith("]")) {
        h = h[0..(h.size - 1)]
    }
    // 去掉结束引号后按 "." 切；段数 > 2 才是子表（[patch.crates-io] 是 2 段）
    let parts = h.split(".", -1)
    if (parts.size <= 2) {
        return ""
    }
    var last = parts[parts.size - 1].trimAscii()
    // [patch."https://host/repo.git"] 这种两段形态里带引号——不是子表
    if (last.startsWith("\"") || last.endsWith("\"")) {
        return ""
    }
    // [patch."https://host/x.git".tauri] 的末段可能有尾引号
    last = last.replace("\"", "")
    return last
}

/** patch 子表内的属性键（不是 crate 名） */
func isPatchAttrKey(key: String): Bool {
    for (k in ["git", "rev", "branch", "tag", "path", "version", "package", "features", "default-features", "optional"]) {
        if (key == k) {
            return true
        }
    }
    return false
}

// ===== 规则表（每条都有实测出处，见文件头）=====

/** 桌面 GTK/glib 依赖链（registry 版 wry/tao 的传递依赖；OHOS 目标上必不可编） */
func isDesktopGtkCrate(name: String): Bool {
    for (k in ["glib-sys", "gobject-sys", "gio-sys", "gdk-sys", "gdk-pixbuf-sys",
        "pango-sys", "cairo-sys-rs", "atk-sys", "gtk-sys", "webkit2gtk-sys", "soup-sys"]) {
        if (name == k) {
            return true
        }
    }
    return false
}

/**
 * 系统总线（D-Bus）/ 桌面会话类依赖。
 *
 * 2026-11-19 R-2 压测补：`mark_note` 交叉编译的**唯一** crate 级失败点是 `libdbus-sys`
 * （build script 走 pkg-config 找 `dbus-1`，必然收到
 * `pkg-config has not been configured to support cross-compilation`），
 * 而矩阵此前按"表外 crate 默认直编"判它**可用** ⇒ 一次真 FN。
 *
 * 与 GTK 那族的区别（所以另立一条、不并进 `isDesktopGtkCrate`）：
 * GTK/glib 链的根因是"wry/tao 没 patch"（patch 后根本不进依赖树）；
 * dbus 系即便 tauri 全 patch 也仍会在依赖树里（宿主的通知/凭据/媒体等能力用它），
 * 必须换实现或降级，而不是"重跑 port 就好"。
 */
func isDesktopSysBusCrate(name: String): Bool {
    for (k in ["libdbus-sys", "dbus", "secret-service"]) {
        if (name == k) {
            return true
        }
    }
    return false
}

/**
 * tauri 插件与 **OHOS fork 版 tauri** 的字段漂移（2026-11-19 EcoPaste 实测的 FN）。
 *
 * `tauri-plugin-updater 2.10.1` 的 AppImage 分支用 `target_os = "linux"` 判定，
 * 而鸿蒙的 `target_os` 同样是 linux ⇒ 编进 `tauri Env.appimage`，可 fork 的 `Env` 没这个字段：
 * `error[E0609]: no field 'appimage' on type 'Env'`。
 * 矩阵原先只把 `tauri` 系标成"需 patch"，没管**插件**与 fork 的版本/字段漂移。
 *
 * 只点 `updater`（实测证据唯一），不把 `tauri-plugin-*` 一律标红——那会变成过度预测（§4-158 的反向）。
 */
func isTauriPluginDriftCrateOf(name: String): Bool {
    return name == "tauri-plugin-updater"
}

/**
 * CMake 系 C 依赖（build script 走 CMake）：不显式传 `CMAKE_TOOLCHAIN_FILE` 必失败。
 *
 * 2026-11-19 cc-switch 实测的 FN：`aws-lc-sys` 的 build script 把 `OHOS_NDK_HOME` 当 SDK 根，
 * 拼出 `<NDK>/native/native/build/cmake/ohos.toolchain.cmake`（不存在）⇒
 * `failed to run custom build command`。修法是显式传 toolchain 文件（`t2h:build` 的
 * `cmakeToolchainPathOf`，0.39.128），**不是** [patch]——所以档位是"需patch/条件"，不是"不可用"。
 *
 * 只点实测证据覆盖的两个 crate（`aws-lc-rs` 默认后端就是 `aws-lc-sys`），不把所有
 * CMake crate 一刀切——过度预测会砸 Precision（§4-158 的反向）。
 */
func isCMakeToolchainCrateOf(name: String): Bool {
    return name == "aws-lc-sys" || name == "aws-lc-rs"
}

public func applyRule(item: DepItem, patched: HashSet<String>): Unit {
    let name = item.name

    // 0) fork 替换已落：Cargo.toml [patch.*] 里已有这个名字 → 已处置
    if (patched.contains(name)) {
        item.decide(D_OK, "R2-DEPS-100",
            "Cargo.toml [patch.*] 已替换该 crate（OHOS fork 已落档）", "")
        return
    }

    // 1) tauri 全家桶：必须换 OHOS fork（yangyongzhen/tauri feat/open-harmony）
    let tauriForkSet = ["tauri", "tauri-build", "tauri-macros", "tauri-codegen",
        "tauri-utils", "tauri-runtime", "tauri-runtime-wry"]
    for (k in tauriForkSet) {
        if (name == k) {
            item.decide(D_PATCH, "R2-DEPS-001",
                "官方 tauri 无 OHOS 后端；habit-tree/cc-switch 实测均换 yangyongzhen/tauri feat/open-harmony",
                "[patch.crates-io] tauri 系 → git https://github.com/yangyongzhen/tauri rev=e3bf6eb；并钉精确版本（=2.11.5）防 ^ 绕过 patch")
            return
        }
    }
    if (name == "wry") {
        item.decide(D_PATCH, "R2-DEPS-002",
            "wry 官方版无 OHOS；fork 的 tauri-runtime-wry 按 registry 版本声明，workspace patch 不跨工程继承",
            "[patch.crates-io] wry → git https://github.com/tauri-apps/wry rev=6aaf4b8；并钉 wry =\"=0.56.0\" default-features=false")
        return
    }
    if (name == "tao") {
        item.decide(D_PATCH, "R2-DEPS-003",
            "tao 官方版无 OHOS（与 wry 同因：fork 依赖必须一并 patch）",
            "[patch.crates-io] tao → git https://github.com/tauri-apps/tao rev=813572f")
        return
    }
    if (name == "openharmony-ability" || name == "openharmony-ability-derive") {
        item.decide(D_PATCH, "R2-DEPS-004",
            "main 已重构为 1.0.0-beta.1（webview 拆为独立 crate），wry/tauri 的 OHOS 分支仍要求 0.3.0 webview feature",
            "[patch.\"https://github.com/harmony-contrib/openharmony-ability.git\"] → git https://github.com/yangyongzhen/openharmony-ability rev=295a276")
        return
    }

    // 2) 不可用 + 替代（T3-4 替代建议表）
    if (name == "openssl-sys" || name == "native-tls") {
        item.decide(D_NO, "R2-DEPS-010",
            "依赖系统 OpenSSL/安全栈，OHOS 目标下交叉编译失败（P3-4 替代表与案例素材结论）",
            "TLS 改走纯 Rust 栈：rustls + webpki-roots（reqwest 用 default-features=false + features=[\"rustls-tls\"]）")
        return
    }
    if (name == "rfd") {
        item.decide(D_NO, "R2-DEPS-011",
            "rfd 无 OHOS 后端（原生文件对话框能力位缺失，habit-tree「可优化事项」登记为平台限制）；" +
            "Linux 目标下它走 GTK，而鸿蒙的 target_os 也是 linux ⇒ 会把整条 GTK 链拖进交叉编译",
            "把引入它的插件按目标段排除（EcoPaste 2026-11-21 已验证）：" +
            "[target.'cfg(not(target_env = \"ohos\"))'.dependencies] tauri-plugin-dialog = \"2\"；" +
            "对话框能力改经 ArkTS 桥接系统 DocumentViewPicker（dbx 的 crate::dialog 抽象层）")
        return
    }
    // 2a) 文件对话框插件：**它不是"可用"，而是"鸿蒙下必须排除"**（0.39.164，HuLa 实测）
    // 现场：HuLa 的 tauri/tao/wry 全都 patch 到 fork 了，交叉编译仍死在
    //   glib-sys / gobject-sys 的 build script；`cargo tree -i glib-sys --target aarch64-unknown-linux-ohos`
    //   反查才发现上游是 `rfd ← tauri-plugin-dialog ← hula`，与 wry/tao 无关。
    // 旧判据把它判成"可用"（无建议）⇒ agent 只会重复 patch tauri，白烧轮次（§4-130 同族）。
    if (name == "tauri-plugin-dialog") {
        item.decide(D_NO, "R2-DEPS-016",
            "插件本身无 OHOS 后端：它依赖 rfd，Linux 目标下 rfd 走 GTK，而鸿蒙 target_os 也是 linux ⇒ " +
            "glib-sys/gobject-sys 的 build script 报 `pkg-config has not been configured to support cross-compilation`（HuLa 2026-12-01 实测，exit=101）",
            "把本插件移出 [dependencies]、放进 [target.'cfg(not(target_env = \"ohos\"))'.dependencies]；" +
            "同时把 lib.rs 的 .plugin(tauri_plugin_dialog::init()) 用同一 cfg 门控；" +
            "对话框改走 ArkTS DocumentViewPicker 桥（dbx crate::dialog），做不到就登记平台限制")
        return
    }
    // 2a2) Linux 音频后端这一族（0.39.164，HuLa 实测 R2-DEPS-016 之后紧接着撞上）：
    //   `alsa-sys ← alsa ← cpal ← tauri-plugin-mic-recorder` / `rodio`，同一条 pkg-config 交叉编译死法。
    //   与 GTK 那条同源：**鸿蒙 target_os 也是 linux**，Linux 原生后端全被拉进图。
    if (name == "cpal" || name == "alsa" || name == "alsa-sys" || name == "rodio" ||
        name == "tauri-plugin-mic-recorder") {
        item.decide(D_NO, "R2-DEPS-017",
            "Linux 音频后端（cpal → alsa-sys，鸿蒙无 ALSA）：`alsa-sys` 的 build script 报 pkg-config 交叉编译失败" +
            "（HuLa 2026-12-01 实测：GTK 链排除后紧接着就是它）",
            "把引入它的插件/库按目标段排除：[target.'cfg(not(target_env = \"ohos\"))'.dependencies]" +
            "（tauri-plugin-mic-recorder、rodio 等）；代码用 #[cfg(not(target_env = \"ohos\"))] 门控，" +
            "鸿蒙侧返回\"平台限制\"桩；真要录音/放音得接 ArkTS 音频能力")
        return
    }
    // 2b) 桌面 GTK/glib 链（0.14.0 补，依据 2026-10-30 真实交叉编译失败取证）
    // 未迁移工程直接编译 aarch64-unknown-linux-ohos 时，前 8 个失败点全是这条链：
    //   glib-sys / gobject-sys / gio-sys / gdk-sys / gdk-pixbuf-sys / pango-sys
    //   / cairo-sys-rs / atk-sys（它们都是 registry 版 wry/tao 的传递依赖）。
    // 所以它们的"不可用"是**症状**，根因是上游没 patch —— alternative 直说这一点。
    if (isDesktopGtkCrate(name)) {
        item.decide(D_NO, "R2-DEPS-012",
            "桌面 GTK/glib 依赖链，OHOS 无对应平台库（2026-10-30 实测：未 patch 时交叉编译前 8 个失败点全在这条链上）",
            "这条链是**症状**，根因有两种，先用 `cargo tree -i glib-sys --target aarch64-unknown-linux-ohos` 反查上游：" +
            "① 上游是 wry/tao（未 patch）⇒ 把它们 patch 成 OHOS fork（R2-PORT-006），这些 crate 就不会进依赖树；" +
            "② 上游是 `rfd` / `tauri-plugin-dialog` / 其它带 GTK 后端的插件 ⇒ patch tauri 没用，必须把那个插件按目标段排除" +
            "（[target.'cfg(not(target_env = \"ohos\"))'.dependencies]，R2-DEPS-016；HuLa 2026-12-01 实测就是这一支）。" +
            "两种情况都**不要**试图给它们配 pkg-config")
        return
    }

    // 2a3) Wayland/X11 图形后端这一族（0.39.164，HuLa 实测：前两族排掉后紧接着是它）：
    //   `nix 0.26 ← libwayshot ← screenshots`，nix 在 OHOS 的 libc 上缺 `mq_open`/`O_FSYNC` ⇒ 成片报错。
    if (name == "screenshots" || name == "libwayshot" || name == "wayland-backend" ||
        name == "wayland-client" || name == "wayland-protocols") {
        item.decide(D_NO, "R2-DEPS-018",
            "Wayland/X11 图形后端（screenshots → libwayshot → wayland + nix）：鸿蒙没有这些显示服务器协议，" +
            "nix 0.26 在 OHOS 的 libc 上还会缺 `mq_open`/`O_FSYNC`（HuLa 2026-12-01 实测：51 个 E0425）",
            "把截图/录屏类依赖按目标段排除：[target.'cfg(not(target_env = \"ohos\"))'.dependencies]；" +
            "代码用 #[cfg(not(target_env = \"ohos\"))] 门控，鸿蒙侧返回\"平台限制\"桩；" +
            "真截图要走 ArkTS 的窗口/截屏能力（非 Wayland）")
        return
    }

    // 2b) 系统总线（D-Bus）类：**patch 掉 tauri 也解决不了**，必须换实现/降级。
    //     证据见 isDesktopSysBusCrate 的注释（mark_note 实测：唯一 crate 级失败点是 libdbus-sys）。
    if (isDesktopSysBusCrate(name)) {
        item.decide(D_NO, "R2-DEPS-013",
            "系统总线 / 桌面会话类依赖，OHOS 无 D-Bus（2026-11-19 mark_note 实测：build script 走 pkg-config 找 dbus-1 必失败）",
            "换不依赖系统总线的实现（如 zbus 走纯 Rust）或把该能力降级 / 经 ArkTS 桥接系统能力；不要给交叉编译硬配 PKG_CONFIG_SYSROOT_DIR")
        return
    }

    // 2c) tauri 插件与 **OHOS fork 版 tauri** 的字段/版本漂移
    //     （2026-11-19 EcoPaste 实测的 FN：tauri-plugin-updater 2.10.1 ⇒ no field `appimage` on type `Env`）
    if (isTauriPluginDriftCrateOf(name)) {
        item.decide(D_PATCH, "R2-DEPS-014",
            "tauri 插件与 OHOS fork 版 tauri 的字段可能漂移：插件的 Linux 专属分支会编进鸿蒙（target_os 也是 linux），而 fork 的 tauri 缺对应字段",
            "先确认插件版本与 fork 的 tauri 对得上；对不上就 vendor 一份、把 Linux 专属分支按 `not(target_env = \"ohos\")` 收窄，再用 [patch.crates-io] 挂上；或用 cfg 门控让鸿蒙侧不引入该插件")
        return
    }

    // 2d) CMake 系 C 依赖：build script 要 CMake 工具链，路径必须显式传
    //     （2026-11-19 cc-switch 实测的 FN：aws-lc-sys 把 OHOS_NDK_HOME 当 SDK 根 ⇒ native/native）
    if (isCMakeToolchainCrateOf(name)) {
        item.decide(D_PATCH, "R2-DEPS-015",
            "CMake 系 C 依赖：build script 要 CMake 工具链，而 `OHOS_NDK_HOME` 在 CMake 眼里是 SDK 根——不显式传 `CMAKE_TOOLCHAIN_FILE` 会拼出 `<NDK>/native/native/…` 必失败（2026-11-19 cc-switch 实测：`failed to run custom build command for aws-lc-sys v0.44.0`）",
            "显式传 `CMAKE_TOOLCHAIN_FILE=<SDK>/openharmony/native/build/cmake/ohos.toolchain.cmake`（`t2h:build` 0.39.128 起自动钉住，落档 `cmakeToolchain` 字段）；钉上后 crate 级能否编过未复核，如实跟进")
        return
    }

    // 3) 有条件可用（evidence 必须写清条件）
    if (name == "reqwest") {
        item.decide(D_OK, "R2-DEPS-020",
            "OHOS 可编，但 default 走 native-tls 会拉进 openssl-sys → 不可用（cc-switch 实测配置）",
            "default-features=false + features=[\"rustls-tls\",\"json\",\"stream\"]")
        return
    }
    if (name == "dirs") {
        item.decide(D_OK, "R2-DEPS-021",
            "编译可用；但 OHOS 无 HOME 环境变量，dirs::data_dir() 返回 None（habit-tree 移植实测，曾致 setup panic）",
            "运行期路径解析改走沙箱 /data/storage/el2/base/files（R4-001），编译期无需处置")
        return
    }
    if (name == "napi-ohos" || name == "napi-derive-ohos") {
        item.decide(D_OK, "R2-DEPS-022",
            "OHOS 专用 napi 桥接，mobile_entry_point 宏展开必需（habit-tree 实测）", "")
        return
    }

    // 4) 默认：直编（无排除记录）。不冒充"已验证"——evidence 写明待真机确认
    item.decide(D_OK, "R2-DEPS-000",
        "规则库无 OHOS 排除记录，默认直接编译（habit-tree/cc-switch 同类纯 Rust 依赖均直编通过）", "")
}

/** 对整棵依赖树逐项判定 */
public func classifyDeps(items: ArrayList<DepItem>, patched: HashSet<String>): Unit {
    for (item in items) {
        applyRule(item, patched)
    }
}

/** 分档计数（metrics 用） */
public func verdictCounts(items: ArrayList<DepItem>): JsonObject {
    var ok = 0
    var patch = 0
    var no = 0
    for (item in items) {
        if (item.verdict == D_PATCH) {
            patch += 1
        } else if (item.verdict == D_NO) {
            no += 1
        } else {
            ok += 1
        }
    }
    var o = JsonObject()
    o.put("total", JsonInt(items.size))
    o.put("ok", JsonInt(ok))
    o.put("patch", JsonInt(patch))
    o.put("unavailable", JsonInt(no))
    o.put("score", JsonInt(depsScoreOf(items)))
    return o
}

/**
 * 依赖维评分（0–100）：不可用 −15（要换实现/牺牲能力）、需 patch −5（规则可自动改）。
 * 与 scan.cj 的 runtime/api 维同一扣分口径（降级 15 / 改造 5），五维之间可比。
 */
public func depsScoreOf(items: ArrayList<DepItem>): Int64 {
    var deduct: Int64 = 0
    for (item in items) {
        if (item.verdict == D_NO) {
            deduct += 15
        } else if (item.verdict == D_PATCH) {
            deduct += 5
        }
    }
    var score = 100 - deduct
    if (score < 0) {
        score = 0
    }
    return score
}

/**
 * 依赖扫描总入口（T3-5 命令面的后端）。
 * 返回 `lingqu/deps/v1` JSON；读盘失败走 outError（D-013，不静默）。
 */
public func depsScanJson(projectDir: String): JsonObject {
    var root = JsonObject()
    root.put("schema", JsonString("lingqu/deps/v1"))

    var name = projectNameOf(projectDir)
    if (name == "") {
        name = projectDir
    }
    var project = JsonObject()
    project.put("name", JsonString(sanitizeFileName(name)))
    project.put("path", JsonString(projectDir))
    root.put("project", project)

    var outError = ""
    var items = ArrayList<DepItem>()
    var patched = HashSet<String>()

    // ---- 数据源 ①：目标图（0.39.205）----
    // 口径：`cargo tree --target aarch64-unknown-linux-ohos` 才是"这次真的会被编译"的集合。
    // Cargo.lock 是全平台合并视图：被 cfg 门控在桌面段的、被 R2-PORT-018/020/025 移出
    // OHOS 的依赖都还在里面 ⇒ 那些"不可用"预言永远不会被编译验证（R-2 的假 FN 面）。
    var graph = JsonObject()
    graph.put("target", JsonString(DEP_TARGET_TRIPLE))
    var graphSource = G_CARGO_LOCK
    var graphNote = ""
    let manifest = depManifestOf(projectDir)
    graph.put("manifest", JsonString(manifest))
    // 对照开关：`LINGQU_DEPS_SOURCE=lock` 强制走旧口径。存在的唯一理由是
    // **在同一份样本上把"预测面"和"编译面"对比出来**（R-2 的口径实验），
    // 默认不设 = 目标图优先。用了哪个源一定写进 graph.source/graph.note。
    let forcedSource = envOrDep("LINGQU_DEPS_SOURCE", "")
    if (forcedSource == "lock") {
        graphNote = "LINGQU_DEPS_SOURCE=lock：按旧口径（Cargo.lock 全平台视图）扫描"
    } else if (manifest.size > 0) {
        let g = cargoTreeGraphOf(manifest)
        graph.put("cargoCode", JsonInt(g.code))
        graph.put("cargoError", JsonString(g.errorText))
        if (g.items.size > 0) {
            items = dedupeByNameVersion(dropRootOf(g.items, g.rootName))
            graphSource = G_TARGET_GRAPH
            graphNote = "cargo tree --target ${DEP_TARGET_TRIPLE}：${items.size} 个包"
        } else if (g.errorText.size > 0) {
            let hint = cargoTreeFailHintOf(g.errorText)
            graphNote = "cargo tree 失败，回落 Cargo.lock：${g.errorText}" +
                (if (hint.size > 0) { "；${hint}" } else { "" })
        } else {
            graphNote = "cargo tree 没解出任何包，回落 Cargo.lock"
        }
    } else {
        graphNote = "没找到 Cargo.toml（找过 src-tauri/Cargo.toml 与 Cargo.toml），回落 Cargo.lock"
    }

    // ---- 数据源 ②：Cargo.lock 兜底 ----
    if (items.size == 0) {
        // Cargo.lock：src-tauri/ 优先，退回工程根
        let lockA = projectDir + "/src-tauri/Cargo.lock"
        let lockB = projectDir + "/Cargo.lock"
        var lockText: Option<String> = None
        if (exists(Path(lockA))) {
            lockText = readTextOrNone(lockA)
        } else if (exists(Path(lockB))) {
            lockText = readTextOrNone(lockB)
        } else {
            outError = "未找到 Cargo.lock（找过 ${lockA} 与 ${lockB}）——目标目录不是 Rust 工程？" +
                (if (graphNote.size > 0) { "；且 ${graphNote}" } else { "" })
        }
        if (lockText.isSome()) {
            items = parseCargoLock(lockText.getOrThrow())
            // 只去掉「同名同版本」的重复块；**同名不同版本要保留**——Cargo.lock 里
            // 同一个 crate 出现多个版本是常态（如 bitflags 1.x 与 2.x 并存），
            // 以前按名字去重会让 depsTotal 小于真实包数，直接违反 P3 出口判据 3。
            items = dedupeByNameVersion(items)
            graphSource = G_CARGO_LOCK
        }
    }
    graph.put("source", JsonString(graphSource))
    graph.put("note", JsonString(graphNote))
    graph.put("packageCount", JsonInt(Int64(items.size)))
    root.put("graph", graph)

    // Cargo.toml 的 [patch.*]：src-tauri/ 优先，退回工程根
    let tomlA = projectDir + "/src-tauri/Cargo.toml"
    let tomlB = projectDir + "/Cargo.toml"
    var tomlText: Option<String> = None
    if (exists(Path(tomlA))) {
        tomlText = readTextOrNone(tomlA)
    } else if (exists(Path(tomlB))) {
        tomlText = readTextOrNone(tomlB)
    }
    if (tomlText.isSome()) {
        patched = parsePatchedCrates(tomlText.getOrThrow())
    }
    if (tomlText.isNone() && outError == "") {
        outError = "未找到 Cargo.toml（找过 ${tomlA} 与 ${tomlB}）"
    }

    if (outError == "") {
        classifyDeps(items, patched)
        var arr = JsonArray()
        for (item in items) {
            arr.add(item.toJson())
        }
        root.put("items", arr)
        root.put("metrics", verdictCounts(items))
    }
    root.put("outError", JsonString(outError))
    return root
}

func readTextOrNone(path: String): Option<String> {
    try {
        return Some(String.fromUtf8(File.readFrom(path)))
    } catch (e: Exception) {
        // 读不出来就当没有——上层会因 lock 缺失走 outError，不静默吞掉整体
        return None
    }
}

/** 按「名字+版本」去重：只丢真正重复的块，同名多版本全部保留（Cargo.lock 常态） */
func dedupeByNameVersion(items: ArrayList<DepItem>): ArrayList<DepItem> {
    let seen = HashSet<String>()
    let out = ArrayList<DepItem>()
    for (item in items) {
        let k = "${item.name}@${item.version}"
        if (seen.contains(k)) {
            continue
        }
        seen.add(k)
        out.add(item)
    }
    return out
}
