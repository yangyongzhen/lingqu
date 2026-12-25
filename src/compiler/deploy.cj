package lingqu.compiler

import std.collection.*
import stdx.encoding.json.*

/*
 * T5-5 真机部署的纯函数半边：解析 `hdc` 的输出。
 *
 * 实测口径（2026-10-30，hdc 3.2.0d，DevEco 6.1.1.300）：
 *   · `hdc list targets`            → 每行一个序列号；没有设备时是 `[Empty]`
 *   · `hdc list targets -v`         → 还会列出 `COM1  UART  Ready  unknown...  hdc` 这类**串口噪声**，
 *                                     那不是设备（本项目踩过：把 COM 口当设备会误报"幽灵设备"）
 *   · `hdc install -r <hap>`        → 成功含 `install bundle successfully`
 *   · `hdc shell aa start -a <ability> -b <bundle>` → 启动
 *   · `hdc shell hilog` / `hdc hilog`→ 日志
 * 失败码里与本项目指纹库同源的有：9568322（签名/无 device-ids）、9568269（安装路径）、
 * 10106102（锁屏拒绝自动解锁）。
 */

/** hdc 列表里的一个目标（**可能是 Offline / Unauthorized**，用 `usable()` 判能不能用） */
public class HdcDevice {
    public var serial: String
    public var state: String   // 通常为空；`Connected` / `Offline` / `Unauthorized` 原样保留

    public init(serial: String, state: String) {
        this.serial = serial
        this.state = state
    }

    /**
     * 这个目标**现在**能不能用。
     *
     * 起因（0.39.150 实测）：`hdc list targets` 回 `[Empty]`，`hdc list targets -v` 里却有一条
     * `192.168.3.13:46163  TCP  Offline` ——旧解析把 state 取成行尾的 `hdc`，于是这条被判成
     * 「有设备」⇒ 任务书写「真机：**在线**」⇒ agent 拿着一条连不上的设备去 deploy，
     * 白烧轮次后才失败。`Offline` / `Unauthorized` / `Unknown` 都不是"在线"。
     */
    public func usable(): Bool {
        let s = this.state.trimAscii()
        if (s.size == 0) {
            return true
        }
        if (s == "Offline" || s == "Unauthorized" || s == "Unknown") {
            return false
        }
        return true
    }

    public func toJson(): JsonObject {
        var o = JsonObject()
        o.put("serial", JsonString(this.serial))
        o.put("state", JsonString(this.state))
        o.put("usable", JsonBool(this.usable()))
        return o
    }
}

/**
 * 纯函数：从 `hdc list targets -v` 的一行里取**状态**字段。
 *
 * `-v` 的形态是 `<serial>\t<TCP|USB>\t<Connected|Offline|Unauthorized>\t<...>\thdc`，
 * 所以"取最后一个字段"拿到的是 `hdc`（0.39.150 实测的真凶）。这里按已知状态词扫描。
 */
/** 纯函数：按连续空白（空格 / 制表符）切列 */
func splitWhitespaceOf(line: String): Array<String> {
    let out = ArrayList<String>()
    let bytes = line.toArray()
    var i: Int64 = 0
    while (i < Int64(bytes.size)) {
        while (i < Int64(bytes.size) && (bytes[i] == 32u8 || bytes[i] == 9u8)) {
            i += 1
        }
        if (i >= Int64(bytes.size)) {
            break
        }
        let start = i
        while (i < Int64(bytes.size) && bytes[i] != 32u8 && bytes[i] != 9u8) {
            i += 1
        }
        out.add(String.fromUtf8(bytes[start..i]))
    }
    return out.toArray()
}

public func hdcStateOfPartsOf(parts: Array<String>): String {
    var i: Int64 = 1
    while (i < Int64(parts.size)) {
        let p = parts[i].trimAscii()
        if (p == "Connected" || p == "Offline" || p == "Unauthorized" || p == "Ready" || p == "Unknown") {
            return p
        }
        i += 1
    }
    if (parts.size > 1) {
        return parts[parts.size - 1].trimAscii()
    }
    return ""
}

/** 纯函数：只留**现在能用**的目标（`Offline` 的那条是"登记过但连不上"） */
public func onlineHdcTargetsOf(text: String): ArrayList<HdcDevice> {
    let out = ArrayList<HdcDevice>()
    for (d in parseHdcTargets(text)) {
        if (d.usable()) {
            out.add(d)
        }
    }
    return out
}

/** 解析 `hdc list targets`（含 -v 形态）→ 只留真设备 */
public func parseHdcTargets(text: String): ArrayList<HdcDevice> {
    let out = ArrayList<HdcDevice>()
    for (raw in text.split("\n", -1)) {
        let line = raw.trimAscii()
        if (line.size == 0 || line == "[Empty]") {
            continue
        }
        // 串口噪声：COM1  UART  Ready  unknown...  hdc
        if (line.startsWith("COM") || line.contains("UART")) {
            continue
        }
        // 常见形态：`<serial>` 或 `<serial>\t<state>` 或 `<serial>  TCP  Offline`（空格分隔也要认，#35）
        let parts = splitWhitespaceOf(line)
        if (parts.size == 0) {
            continue
        }
        let serial = parts[0].trimAscii()
        if (serial.size == 0) {
            continue
        }
        // 纯串口号再挡一次（防止 COM 无 UART 字样）
        if (isComPort(serial)) {
            continue
        }
        // `-v` 形态：`<serial>\t<TCP|USB>\t<Connected|Offline|Unauthorized>\t<...>\thdc`
        // —— 以前取「最后一个字段」得到的是 `hdc`，于是 Offline 的目标也被当成在线（0.39.150 实测）
        let state = hdcStateOfPartsOf(parts)
        // `127.0.0.1:5555` 这类 TCP 目标后面常跟 Connected/Offline
        var exists = false
        for (d in out) {
            if (d.serial == serial) {
                exists = true
                break
            }
        }
        if (!exists) {
            out.add(HdcDevice(serial, state))
        }
    }
    return out
}

/**
 * 选真机 connect-key：**以在线目标为准，落档里的序列号只在"仍然在线"时才采用**。
 *
 * 起因（0.39.131 真机实测）：设备从 USB（`3QC0124B20000048`）换成无线调试
 * （`192.168.3.105:46163`）后，落档里那条旧序列号对 hdc 已经失效，而旧实现
 * 「落档优先且直接返回」⇒ 每条设备命令都回
 * `[Fail]Not match target founded, check connect-key please`，probe 枚举到 0 个节点、
 * verify 的截图/faultlog 三条命令全挂却仍报「已保存」（§4-38 / §4-75 同族：
 * 落档里的过期值盖掉了现场）。
 *
 * @param liveTargets `hdc list targets -v` 的**原始输出**
 * @param recorded    落档里记的序列号（可能过期，也可能为空）
 * @return 可用的 connect-key；解析不到在线设备时沿用 `recorded`（不比旧行为更差）
 */
public func resolveDeviceKeyOf(liveTargets: String, recorded: String): String {
    let parsed = parseHdcTargets(liveTargets)
    let online = onlineHdcTargetsOf(liveTargets)
    if (online.size == 0) {
        // 列表里明确有目标、但**一台都用不了**（Offline / Unauthorized）⇒ 就是没有可用设备，
        // 别拿落档旧号硬试（`hdc -t <离线号>` 一律回 `Not match target founded`，§4-184 同族）
        if (parsed.size > 0) {
            return ""
        }
        // 列表整段空白（hdc 没跑起来 / 老版本不给列表）⇒ 没有证据，只好沿用落档
        return recorded
    }
    for (d in online) {
        if (d.serial == recorded) {
            // 仍然在线 → 用落档那份，历史证据与本次取证的键保持一致
            return recorded
        }
    }
    return online[0].serial
}

/**
 * 合并 `hdc list targets -v` 与 `hdc list targets` 的原始输出，挑一份"真的有设备"的。
 *
 * 起因（2026-11-27 无线真机，用户反馈「聊天里说了几遍真机已连接，cjh 还在启动模拟器」）：
 * 无线调试下 `list targets -v` 会**偶发只列 `COM1`/`COM2` 串口噪声、甚至整段为空**，
 * 而同一时刻 `list targets`（不带 -v）却有 `192.168.3.13:46163`。只认 `-v` ⇒ 把"已连上的真机"
 * 判成"没有设备" ⇒ 任务书写「真机不在线」 ⇒ agent 自己去找模拟器（§4-38 同族：
 * 观测手段的缺口被读成"世界就是这个样子"）。
 *
 * 判据：`-v` 解析出设备就用 `-v`（它带 state，证据更全）；否则纯列表能解析出设备就用纯列表；
 * 两者都没有时把 `-v` 原样返回（保留串口噪声，便于事后看现场）。
 */
public func mergeHdcTargetsTextOf(verbose: String, plain: String): String {
    // 0.39.150：判据从"解析出设备"改成"解析出**能用**的设备"——`-v` 里那条 Offline
    // 不算有设备，否则会把「连不上」写成「真机在线」（实测：list 是 [Empty]、-v 是 Offline，任务书却写在线）
    if (onlineHdcTargetsOf(verbose).size > 0) {
        return verbose
    }
    if (onlineHdcTargetsOf(plain).size > 0) {
        return plain
    }
    return verbose
}

/** COM1 / COM12 这类串口名 */func isComPort(s: String): Bool {    if (!s.startsWith("COM")) {
        return false
    }
    if (s.size <= 3) {
        return false
    }
    let rest = s[3..]
    for (b in rest.toArray()) {
        if (b < 48 || b > 57) {
            return false
        }
    }
    return true
}

/** 部署动作的结果 */
public class DeployStep {
    public var name: String
    public var ok: Bool
    public var detail: String
    /** hdc 输出里的失败码（9568322 等），没有则 0 */
    public var failCode: Int64

    public init(name: String, ok: Bool, detail: String, failCode: Int64) {
        this.name = name
        this.ok = ok
        this.detail = detail
        this.failCode = failCode
    }

    public func toJson(): JsonObject {
        var o = JsonObject()
        o.put("name", JsonString(this.name))
        o.put("ok", JsonBool(this.ok))
        o.put("detail", JsonString(this.detail))
        o.put("failCode", JsonInt(this.failCode))
        return o
    }
}

/** hdc 输出里的已知失败码（与 diagnose.cj 的指纹库同源；直接比字面量，不依赖字符串→数字解析） */
public func hdcFailCodeOf(text: String): Int64 {
    if (text.contains("9568322")) {
        return 9568322
    }
    if (text.contains("9568269")) {
        return 9568269
    }
    if (text.contains("10106102")) {
        return 10106102
    }
    if (text.contains("9568332")) {
        return 9568332
    }
    if (text.contains("9568289")) {
        return 9568289
    }
    if (text.contains("9568423")) {
        return 9568423
    }
    // 0.39.109：**不认识的码也得算失败**。原先只认上面 5 个硬编码码，别的码一律回 0，
    // 而调用方兜底是 `exitCode == 0 && code == 0` ⇒ 真机实测 9568423（device unauthorized）
    // 被判成「安装成功」并继续 `aa start`（起的是设备上的旧版本），探针就会静默测旧 build。
    return genericFailCodeOf(text)
}

/**
 * 从输出里按 `code:<数字>` 取任意失败码（找不到回 0）。
 * 只认 ≥5 位数字，避开 `code: 0` 这类正常字段；不依赖已知码清单。
 */
public func genericFailCodeOf(text: String): Int64 {
    let bytes = text.toArray()
    let n = bytes.size
    var i: Int64 = 0
    while (i + 4 < n) {
        // 逐字节认 "code:"（不依赖 indexOf 的 Option 返回值，见 §4-59 的同族坑）
        if (bytes[i] == 99 && bytes[i + 1] == 111 && bytes[i + 2] == 100 && bytes[i + 3] == 101 && bytes[i + 4] == 58) {
            var j = i + 5
            var value: Int64 = 0
            var digits: Int64 = 0
            while (j < n) {
                let b = Int64(bytes[j])
                if (b < 48 || b > 57) {
                    break
                }
                value = value * 10 + (b - 48)
                j++
                digits++
            }
            if (digits >= 5) {
                return value
            }
            i = j
        } else {
            i++
        }
    }
    return 0
}

/** 输出里出现明确的失败字样（与失败码互补：没码但有 error 也算失败） */
public func hdcErrorTextSeen(text: String): Bool {
    if (text.contains("error:")) {
        return true
    }
    if (text.contains("failed to install")) {
        return true
    }
    if (text.contains("failed to start")) {
        return true
    }
    return false
}

/** 失败码 → 处置建议（与 FP-012/013/014 口径一致） */
public func hdcFailHintOf(code: Int64): String {
    match (code) {
        case 9568322 => return "签名/release 分发问题：装机的 profile 缺 device-ids 或不是调试签名 → 换 debug 签名或把设备 UDID 加进 profile（FP-012）"
        case 9568269 => return "hdc file send 会保留源目录结构 → 先 cd 到 HAP 所在目录再发文件名（FP-013）"
        case 10106102 => return "设备在锁屏，拒绝自动解锁 → 解锁后重试（FP-014）"
        case 9568332 => return "同包名已装过**另一套签名**的版本 → 先卸载再装（工具会自动做一次，仍失败就手动 `bm uninstall -n <bundle>`）"
        case 9568423 => return "**这台设备的 UDID 不在 profile 的 device-ids 里** → `lingqu-cli sign --auto --path .` 重新签发（要浏览器登录一次 AGC），再 `hap` + `deploy`；别去改编译参数"
        case _ => return ""
    }
}

/**
 * 解析 `hdc install` 的结果。
 * 成功判据：输出含 `install bundle successfully` 且退出码 0（退出码由命令层给，这里只看文本）。
 */
public func parseInstallResult(text: String, exitCode: Int64): DeployStep {
    let code = hdcFailCodeOf(text)
    if (text.contains("install bundle successfully")) {
        return DeployStep("install", true, "install bundle successfully", 0)
    }
    var detail = firstErrorLine(text)
    if (detail == "") {
        detail = firstLines(text, 3)
    }
    let hint = hdcFailHintOf(code)
    if (hint != "") {
        detail = detail + " ｜ 处置：" + hint
    }
    return DeployStep("install", exitCode == 0 && code == 0 && !hdcErrorTextSeen(text), detail, code)
}

/** 解析 `aa start` 的结果：成功含 `start ability successfully` 或 `StartAbility success` */
public func parseStartResult(text: String, exitCode: Int64): DeployStep {
    let started = text.contains("start ability successfully") || text.contains("StartAbility success") || text.contains("Operation successful")
    if (started) {
        return DeployStep("start", true, "ability started", 0)
    }
    let code = hdcFailCodeOf(text)
    var detail = firstErrorLine(text)
    if (detail == "") {
        detail = firstLines(text, 3)
    }
    let hint = hdcFailHintOf(code)
    if (hint != "") {
        detail = detail + " ｜ 处置：" + hint
    }
    return DeployStep("start", exitCode == 0 && code == 0 && !hdcErrorTextSeen(text), detail, code)
}

/** hilog 尾部：取最后 n 行非空日志（给界面与证据用） */
public func hilogTail(text: String, n: Int64): ArrayList<String> {
    let all = ArrayList<String>()
    for (raw in text.split("\n", -1)) {
        let t = raw.trimAscii()
        if (t != "") {
            all.add(t)
        }
    }
    let out = ArrayList<String>()
    var start: Int64 = 0
    if (all.size > n) {
        start = all.size - n
    }
    var i = start
    while (i < all.size) {
        out.add(all[i])
        i += 1
    }
    return out
}

/**
 * 纯函数：hilog 里有没有**页面真的加载完成**的证据（0.39.181）。
 *
 * 判据：某一行同时含 `OnPageEnd` 与 `200`（ArkWeb 的页面结束回调带 httpStatusCode）。
 * 为什么要它：`hilogHealthy` 只证明"启动那几秒没崩栈"，白屏/起来即退照样能通过——
 * 0.39.180 实测 HuLa 就是"verify 判 pass、真机白屏"，blank 截图也算"有截图"。
 */
public func pageLoadedOf(hilogText: String): Bool {
    for (line in hilogText.replace("\r\n", "\n").split("\n", -1)) {
        if (line.contains("OnPageEnd") && line.contains("200")) {
            return true
        }
    }
    return false
}

/**
 * 0.39.245：页面加载证据**自采文件**（设备端过滤流落盘，note-gen 真机 2026-12-25 实测）。
 *
 * 为什么不再只靠 `hilog -x | grep OnPageEnd`：新 HAP 真渲染成功后，ArkWeb 的
 * `scheme_handler` DEBUG 日志（90+ 请求的读/写管道日志）1 秒内就把默认 512KB 的 app
 * 缓冲冲爆，把最早的 `OnPageEnd httpStatusCode:200` 整组 `nweb_handler_delegate` 行挤掉——
 * `hilog -x` 事后怎么 grep 都是 0（连 `hilog -Q pidoff` 都救不了），于是 `deploy` 把
 * 真渲染记成 `pageLoaded=false`、`verify` 的 `launch` 记 `unknown`。
 * 而 `hilog -e OnPageEnd` 是**流式过滤**：行写出的瞬间就落到文件，不受缓冲淘汰影响。
 *
 * 用法（deploy 已接）：`aa start` **之前**挂后台过滤流并清空旧日志 →
 * 启动后轮询 `cat` 该文件 → 把命中行计入 `.lingqu/deploy/<工程>.log`（`[page-evidence]` 小节）。
 */
public let PAGE_EVIDENCE_PATH: String = "/data/local/tmp/lingqu_page_evidence.log"

/**
 * 设备端 shell 命令：清 hilog 缓冲 + 挂限时后台 `hilog -e OnPageEnd` 过滤流写到文件。
 * 必须**在 `aa start` 之前**执行；`timeout 30` 让流自收，不留常驻进程。
 */
public func pageEvidenceCaptureCmdOf(filePath: String): String {
    return "sh -c 'hilog -r; rm -f " + filePath + "; timeout 30 hilog -e OnPageEnd > " + filePath +
        " 2>&1 </dev/null &'"
}

/** 设备端 shell 命令：读取页面证据自采文件（轮询用；不存在时输出空） */
public func pageEvidenceReadCmdOf(filePath: String): String {
    return "cat " + filePath + " 2>/dev/null"
}

/** deploy 诊断文件（.lingqu/deploy/<工程>.log）里的页面证据小节头 */
public func pageEvidenceLogHeaderOf(linesCount: Int64): String {
    return "[page-evidence] source=device-stream file=${PAGE_EVIDENCE_PATH} lines=${linesCount}"
}

/** 页面加载证据的补捞预算与步长（0.39.203） */
public let PAGE_LOAD_POLL_MS: Int64 = 20000
public let PAGE_LOAD_STEP_MS: Int64 = 2000

/**
 * 纯函数：页面加载证据的轮询决策（0.39.203）。
 *
 * 为什么需要：`deploy` 原来是**启动后抓一次 `hilog -x` 快照**，而 `OnPageEnd httpStatusCode:200`
 * 往往晚几秒才出现 ⇒ 抓到"没有"就写 `pageLoaded=false`，于是**真渲染也被记成未测**
 * （m3u8dl 实测：截图完整渲染、hilog 里确实有 `OnPageEnd 200`，落档却是 `pageLoaded=false`）。
 *
 * 返回：`0` = 已命中，停 · `1` = 继续轮询 · `2` = 预算用尽，停（按"未加载"记）
 */
public func pageLoadPollStateOf(loaded: Bool, elapsedMs: Int64): Int64 {
    if (loaded) {
        return 0
    }
    if (elapsedMs >= PAGE_LOAD_POLL_MS) {
        return 2
    }
    return 1
}

/** hilog 里是否出现崩溃/panic 痕迹（真机可用性判断的第一道筛子） */
public func hilogLooksHealthy(text: String): Bool {
    for (marker in ["[panic]", "SIGABRT", "SIGSEGV", "FATAL EXCEPTION", "JavaScript error"]) {
        if (text.contains(marker)) {
            return false
        }
    }
    return true
}

/**
 * hilog 里 ArkWeb 控制台的 JS 报错行（B2，0.39.241）。
 *
 * 为什么要有它：2026-12-24 note-gen 实测——`pageLoaded=true`、`hilogHealthy=true`、8 步 8/8 done，
 * 真机屏幕却是应用自己的错误恢复页（`Cannot read properties of null (reading 'getItem')`）。
 * `hilogHealthy` 只看崩溃/panic，看不见这类 JS 报错；旧口径只能靠「窗口没有 url」猜白页，
 * 而真正的证据就在 hilog 的 `ARKWEB-CONSOLE` 行里。
 */
public func consoleErrorLinesOf(hilogText: String): ArrayList<String> {
    let out = ArrayList<String>()
    for (raw in hilogText.replace("\r\n", "\n").split("\n", -1)) {
        let line = raw.trimAscii()
        if (!line.contains("ARKWEB-CONSOLE")) {
            continue
        }
        if (line.contains("TypeError") || line.contains("ReferenceError") || line.contains("SyntaxError") ||
            line.contains("Uncaught") || line.contains("is not a function") || line.contains("Cannot read propert")) {
            out.add(line)
        }
    }
    return out
}

/** 一条 ArkWeb 控制台报错的根因提示（纯函数；空串 = 不认识） */
public func consoleErrorHintOf(line: String): String {
    if (line.contains("getItem") || line.contains("localStorage")) {
        return "ArkWeb 默认不开 DOM storage ⇒ window.localStorage 是 null —— 在 @ohos-rs/ability 的 " +
            "DefaultWebview.ets 的 Web({...}) 链补 .domStorageAccess(true)（vendored file: 依赖）后重编 HAP 再复验"
    }
    return ""
}

/** 部署结论里挂的「页面有 JS 报错（应用错误页）」一句（B3，纯函数；count<=0 返回空串） */
public func consoleErrorNoteOf(count: Int64, first: String, hint: String): String {
    if (count <= 0) {
        return ""
    }
    var s = "，但页面有 JS 报错（应用自己的错误页，ArkWeb 控制台 ${count} 条）"
    if (first.size > 0) {
        s += "：${first}"
    }
    if (hint.size > 0) {
        s += " —— ${hint}"
    }
    return s
}

/** 部署体检结论（`t2h:deploy` 的判定层，纯函数） */
public class DeployVerdict {
    public var ok: Bool = false
    public var reason: String = ""
    public var nextStep: String = ""

    public func toJson(): JsonObject {
        var o = JsonObject()
        o.put("ok", JsonBool(this.ok))
        o.put("reason", JsonString(this.reason))
        o.put("nextStep", JsonString(this.nextStep))
        return o
    }
}

/**
 * 一次部署的四段结论 → 一句话判定 + 可执行下一步。
 *
 * 顺序有意为之：**先设备、再安装、再启动、最后看日志**——每一段都是下一段的前提，
 * 报最靠前的那段失败（后面的"失败"只是前因的后果，报出来反而误导人）。
 * 特别地：`install` 成功但 `aa start` 失败时，多半是 **ability 名/bundle 名不对**，
 * 而**不是**签名或包的问题（这两个我们在 0.17.0 真机上实测过区别）。
 */
public func judgeDeploy(hasDevice: Bool, installOk: Bool, startOk: Bool, hilogHealthy: Bool,
    serial: String, failCode: Int64): DeployVerdict {
    let v = DeployVerdict()
    if (!hasDevice) {
        v.ok = false
        v.reason = "没有在线设备（`hdc list targets` 为空；注意挡掉 `COM1 UART Ready` 这类串口噪声）"
        v.nextStep = "连上鸿蒙设备并开启 USB 调试，或用 `serial` 参数指定目标"
        return v
    }
    if (!installOk) {
        v.ok = false
        v.reason = "安装失败（设备 ${serial}）" + (if (failCode != 0) { "，失败码 ${failCode}" } else { "" })
        v.nextStep = if (failCode != 0) { hdcFailHintOf(failCode) } else { "看 .lingqu/deploy/<工程>.log 里的 hdc 原文" }
        return v
    }
    if (!startOk) {
        v.ok = false
        v.reason = "装上了但启动失败（设备 ${serial}）——多半是 ability/bundle 名不对，不是签名问题"
        v.nextStep = "确认 `aa start -a <ability> -b <bundle>` 的名字：ability 默认 EntryAbility，bundle 在 AppScope/app.json5"
        return v
    }
    if (!hilogHealthy) {
        v.ok = false
        v.reason = "启动成功，但 hilog 里有崩溃/panic 痕迹"
        v.nextStep = "看落档的 hilog 尾部与 /data/log/faultlog/faultlogger/；崩在 ArkTS 侧多半是缺 .so 或资源"
        return v
    }
    v.ok = true
    v.reason = "安装 + 启动成功，hilog 无崩溃痕迹（设备 ${serial}）"
    v.nextStep = "截图确认界面（人眼）；核心功能清单见 ⑥ 屏"
    return v
}

/**
 * 0.39.221：**页面没加载（已判定）就不许算"部署通过"**。
 *
 * 现场（2026-12-10 干净 HuLa 真机）：`install.ok=true`、`start.ok=true`、`hilogHealthy=true`，
 * 而 `pageLoaded=false`（hilog 里根本没有 `OnPageEnd`）——`judgeDeploy` 照旧给
 * `verdict.ok=true`「安装 + 启动成功，hilog 无崩溃痕迹」。于是八步报 100% 全绿，
 * 屏幕上却是纯黑：**"起得来"被当成了"界面出来了"**（§4-63 第三态）。
 *
 * 三态口径（与 §4-63 一致，不许把"没测到"写成"没通过"，也不许反过来）：
 *   pageLoadedKnown=false  ⇒ 抓不到 hilog，**未测** ⇒ 不说话（不许因此判失败）
 *   pageLoadedKnown=true ∧ pageLoaded=true  ⇒ 真渲染了 ⇒ 不说话
 *   pageLoadedKnown=true ∧ pageLoaded=false ⇒ **已判定没加载** ⇒ 返回降级理由
 */
public func pageLoadGateNoteOf(pageLoaded: Bool, pageLoadedKnown: Bool): String {
    if (!pageLoadedKnown) {
        return ""
    }
    if (pageLoaded) {
        return ""
    }
    return "，但页面没有加载完成（hilog 里没有 OnPageEnd）——装得上、起得来不等于界面出来了"
}

/**
 * 0.39.224：页面**已加载**、但窗口没有 `url` ⇒ **渲染未证实**（白页风险）。
 *
 * 现场（2026-12-12 干净 HuLa，界面驱动全流程）：`pageLoaded=true`、`verdict.ok=true`、
 * 「全部通过（8 步）」+「可用率 83%」，真机屏幕却是**纯白**；`windowUrlGap` 早写着
 * 「窗口 "main" 没有 url」。旧实现只把这句话塞进 `nextStep`，没有任何东西拿它改结论
 * ⇒ 「八步全绿」与「屏幕纯白」并存。
 *
 * 为什么不判失败：`url` 属应用专属，四仓对比里 `m3u8dl-tauri-ohos` / `note-gen-ohos`
 * **不设 url 也正常**——判失败会制造假红。按 §4-63 的三态口径，这是**第三态「未证实」**：
 * 结论后面必须挂出来，`renderUnproven` 落档为 true，`verify` 的 `launch` 项据此记 `unknown`。
 */
public func renderUnprovenNoteOf(pageLoaded: Bool, windowUrlGap: String): String {
    if (!pageLoaded) {
        return ""
    }
    if (windowUrlGap.size == 0) {
        return ""
    }
    return "，但**渲染未证实**：${windowUrlGap}" +
        "——页面已加载却不进任何路由，屏幕可能纯白（白页）或停在应用自己的错误页（看 hilog 的 ARKWEB-CONSOLE / 真机截图）"
}

