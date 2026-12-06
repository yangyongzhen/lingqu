package lingqu

import std.collection.*
import stdx.encoding.json.*

/**
 * A4「鸿蒙原生能力位矩阵」（需求追踪 R-3，2026-12-06）。
 *
 * 为什么需要它：`verify` 原来的"核心功能可用率"统计的是**工程自报的窄清单**
 * （比如 habit-tree 只有 6 项），一被追问"文件选择框/剪贴板/通知/托盘能不能用"就撑不住。
 * 这里把"系统能力位"做成**唯一真相点**：逐项写清 Windows 现状、鸿蒙实测结果、证据与处置，
 * A4 的数字再由本矩阵算出（而不是各工程自己报）。
 *
 * 三个处置档（与 D-020 同口径）：
 *   - `app`     鸿蒙上有**落地等价物**（App 侧能实现，已实测或代码+证据齐备）
 *   - `limit`   **平台限制**：鸿蒙上确实做不到（已实测/已坐实），产品上必须降级并登记
 *   - `unknown` **未测**：不进分母，但必须在报告里写出来（"没测"不等于"不能"）
 *
 * 可用率 = app / (app + limit)——`limit` 要计入分母（它确实是用户用不到的能力），
 * `unknown` 不计入分母但必须在同一句里报条数（§4-63 第三态：跑了但没测到）。
 */

/** 一个能力位 */
public class CapItem {
    public var domain: String = ""
    public var item: String = ""
    public var windows: String = ""
    public var ohos: String = ""
    /** app | limit | unknown */
    public var disposition: String = ""
    public var evidence: String = ""
    public var note: String = ""

    public init(domain: String, item: String, windows: String, ohos: String, disposition: String,
        evidence: String, note: String) {
        this.domain = domain
        this.item = item
        this.windows = windows
        this.ohos = ohos
        this.disposition = disposition
        this.evidence = evidence
        this.note = note
    }
}

/** 矩阵统计（A4 的新口径） */
public class CapVerdict {
    public var total: Int64 = 0
    public var app: Int64 = 0
    public var limit: Int64 = 0
    public var unknown: Int64 = 0
    /** 已实测 = app + limit */
    public var tested: Int64 = 0
    /** app / tested × 100；tested = 0 时 -1（"没测"不是"0%"） */
    public var ratePercent: Int64 = -1

    public init() {}
}

/**
 * 能力位清单（**唯一真相点**）。
 *
 * 每一条都来自本项目的真实取证，不写"大概能用"：
 * - 证据列写清"谁在什么条件下验到了什么"，没有证据的一律 `unknown`；
 * - 处置写 `limit` 的必须能指向一条踩坑记录（AGENTS §4-xxx）。
 */
public func capabilityCatalog(): Array<CapItem> {
    let out = ArrayList<CapItem>()

    // ===== 文件系统 =====
    out.add(CapItem("文件系统", "文件选择框", "可用（rfd / tauri-plugin-dialog）",
        "可用：ArkTS `DocumentViewPicker` 桥（picker 可见弹出 + Rust→ArkTS→Rust 双向通道已验）",
        "app",
        "HuLa 真机 2026-12-06：探针触发后系统文件选择器可见弹出（截图）；ack={ok:true,pending:true,dir:…} 与 " +
            "result 回投均被 Rust 读到",
        "「用户真选一个文件 → 路径回填」还差一次人工点选（uitest 点不进 picker 那个 ability 的列表）"))
    out.add(CapItem("文件系统", "保存对话框", "可用（rfd save dialog）",
        "可用：`DocumentSavePicker.save()` 弹出「选择路径」并按默认名+后缀保存，回 `file://` uri",
        "app",
        "HuLa 真机 2026-12-06：补 `DocumentSaveOptions.fileSuffixChoices` 后弹窗可见（截图「选择路径 / " +
            "文件保存为：lingqu-save-probe.txt / .txt」），确认后 result={ok:true,paths:[\"file://docs/storage/…\"]}",
        "缺 `fileSuffixChoices` 时 save() 会**静默返回空数组、连弹窗都不出**（catch 也不触发）——" +
            "这与 select() 的行为完全不同，别互相推断"))
    out.add(CapItem("文件系统", "沙箱读写", "可用（std::fs）",
        "可用：应用沙箱 `/data/storage/el2/base/haps/entry/files` 可读写",
        "app",
        "HuLa 真机：panic-early.log / exit-err.txt / logs/hula.log / db.sqlite 均成功落盘并被 `hdc file recv -b` 取回",
        "路径 API 不可信（`app_data_dir()` 返回桌面风格路径）——必须先 `create_dir_all` 或走 `resolve_app_data_dir`"))
    out.add(CapItem("文件系统", "打开外部目录/文件", "可用（explorer / opener）",
        "受限：三方应用打不开应用沙箱目录；单文件可走 `viewData`",
        "limit",
        "EcoPaste 真机 2026-11-21：裸 uri / `inode/directory` / 显式 files+EntryAbility 三种全被拒，目录 uri 被 WPS 抢走",
        "产品上如实 toast 沙箱路径（`hdc file recv` 可取回），文件才走 viewData（§4-187）"))

    // ===== 系统 UI =====
    out.add(CapItem("系统 UI", "系统通知", "可用（tauri-plugin-notification）",
        "可用：`requestEnableNotification()` 通过后 `publish()` 成功，活动通知数 active=1",
        "app",
        "HuLa 真机 2026-12-06：直接 publish 回 1600004（开关未开）；先 requestEnableNotification 再 publish " +
            "⇒ value=\"notif-published active=1\"",
        "1600004 = 本应用通知开关未开，不是能力缺失；先请求开启再发布。" +
            "第二样本（m3u8dl）实测：开关未开时 `requestEnableNotification()` 可能**不 resolve**（60s 无结果）⇒ 探针要自带超时，别当成桥不通"))
    out.add(CapItem("系统 UI", "托盘图标", "可用（TrayIcon）",
        "不可用：鸿蒙没有托盘——托盘优先工程必须替它决定首窗路由",
        "limit",
        "HuLa 真机 2026-12-06：原始 `tauri.conf.json` 的 `windows: []`（窗口由前端运行时创建、靠托盘点开），" +
            "鸿蒙没有托盘 ⇒ 必须按桌面第一个窗口的路由（`/login`）设首窗",
        "首窗 label 必须非 `main`，否则与 ability 默认页抢同名 webview（§4-203/§4-234）"))
    out.add(CapItem("系统 UI", "全局快捷键", "可用（tauri-plugin-global-shortcut）",
        "可用：`inputConsumer.on('hotkeyChange', {preKeys:[2072],finalKey:2090}, cb)` 真机注册成功",
        "app",
        "HuLa 真机 2026-12-06：① `.d.ts` 查明真实签名是 on('hotkeyChange', " +
            "HotkeyOptions{preKeys,finalKey,isRepeat?}, callback)（文档里的 'key'/'hotkey' 与 " +
            "isFinalKeyDown 都不存在）；② 键码必须取自 KeyCode 枚举（KEYCODE_CTRL_LEFT=2072、" +
            "KEYCODE_F1=2090），先前自造的 2017/2074 回 **401 参数错误**；③ 最终 value=\"hotkey-registered\"",
        "两个坑：键码要查 `@ohos.multimodalInput.keyCode.d.ts`；探针读结果不能预删——" +
            "ArkTS 同步分支在 ack 返回前就写好结果了（详见 AGENTS §4-265）"))
    out.add(CapItem("系统 UI", "窗口管理（多窗/置顶/尺寸）", "可用（WebviewWindowBuilder）",
        "部分可用：能建窗与设尺寸；`center/maximizable/decorations` 等被 `cfg(desktop)` 门控，鸿蒙侧没有",
        "app",
        "dbx 真机 2026-12-06：窗口正常创建、页面渲染；`.center()/.maximizable()` 一类方法在 OHOS 编不过（§4-174）",
        "鸿蒙上要按 cfg 拆链，只用 title/inner_size/resizable/visible 那几个"))

    // ===== 数据与凭据 =====
    out.add(CapItem("数据与凭据", "本地数据库（SQLite/redb）", "可用（sqlx / redb）",
        "可用：走沙箱路径后完整可用（迁移/读写都过）",
        "app",
        "HuLa 真机 2026-12-06：`sea_orm` 迁移全部 applied、`Database path: …/files/db.sqlite` 正常",
        "必须用 `resolve_app_data_dir` 之类的沙箱路径；裸 `app_data_dir()` 会拿到不可写路径 ⇒ setup Err ⇒ abort（§4-199）"))
    out.add(CapItem("数据与凭据", "系统凭据存储（keychain）", "可用（keyring / OS 凭据）",
        "可用：`@kit.AssetStoreKit` 的 `asset.add` + `asset.query` 正常（回 1 行）",
        "app",
        "HuLa 真机 2026-12-06：`asset.add({SECRET,ALIAS,ACCESSIBILITY})` → `asset.query({ALIAS,RETURN_TYPE:ALL})` " +
            "⇒ value=\"keychain-ok rows=1\"（纯 API，不需用户点击）",
        "Alias/SECRET 要转成 Uint8Array（`util.TextEncoder`）；ACCESSIBILITY 建议 DEVICE_FIRST_UNLOCKED"))

    // ===== 媒体 =====
    out.add(CapItem("媒体", "音频播放", "可用（rodio / cpal）",
        "可用（需换桥）：Rust 侧的 alsa 后端在鸿蒙不可用，但 ArkTS `AudioKit` 能直接播",
        "app",
        "HuLa 真机 2026-12-06：`audio.createAudioRenderer(48k/双声道/S16LE)` → `start()` " +
            "⇒ value=\"audio-running state=2\"（AudioRenderer 到 RUNNING）；交叉编译侧 alsa-sys 仍需 R2-DEPS-017 摘出",
        "做法：Rust 侧把播放降级成\"发指令给 ArkTS\"，由 AudioKit 播；别指望 cpal/alsa 在鸿蒙落地"))
    out.add(CapItem("媒体", "录音", "可用（cpal）",
        "可用（需换桥）：Rust 的 alsa 后端不可用，ArkTS `AudioKit` 的 Capturer 可用",
        "app",
        "HuLa 真机 2026-12-06：声明 MICROPHONE + `requestPermissionsFromUser`（用户点允许）后 " +
            "`createAudioCapturer` → `start()` ⇒ value=\"mic-running state=2 granted=1\"",
        "必须先拿到 MICROPHONE（user_grant，会弹授权框）；没有权限时 createAudioCapturer 回 **6800301**"))
    out.add(CapItem("媒体", "相机", "可用（nokhwa 等）",
        "可用（需桥）：`@kit.CameraKit` 能列设备并 open input",
        "app",
        "HuLa 真机 2026-12-06：声明 CAMERA + `requestPermissionsFromUser`（用户点允许）后 " +
            "`getCameraManager().getSupportedCameras()` 得 2 个设备，`createCameraInput().open()` 成功 " +
            "⇒ value=\"cam-open devices=2 granted=1\"",
        "`createCameraInput()` 是**同步**返回 CameraInput（不能 .then），只有 `open()` 是 Promise"))
    out.add(CapItem("媒体", "屏幕录制/截屏", "可用（screenshots）",
        "不可用（平台限制坐实）：声明 `ohos.permission.CAPTURE_SCREEN` 会让**安装直接被拒**",
        "limit",
        "HuLa 真机 2026-12-06：module.json5 声明 CAPTURE_SCREEN ⇒ 安装失败 **9568289**" +
            "（grant request permissions failed，与剪贴板 READ_PASTEBOARD 同一族）；" +
            "不声明时 Rust 侧 `screenshots → libwayshot → nix` 又编不过（R2-PORT-020）",
        "三方应用这条路两头堵：装不上 hold 不住系统级权限、也没有等价的三方 API；" +
            "只能登记 platform limit，并在报告「没做什么」里写明"))

    // ===== 网络 =====
    out.add(CapItem("网络", "HTTP / SSE 流式", "可用（reqwest）",
        "可用：接 rustls 后可用；`tauri-plugin-http` 在鸿蒙 init EPERM，必须前端直连或换 ArkTS",
        "app",
        "HuLa 真机：`[RustWS] WebSocket 连接初始化成功`；cjh 侧 SSE 流在桌面已长期使用",
        "`tauri_plugin_http` 鸿蒙不可用（FP-027 / R2-PORT-022）；`reqwest` 必须关 default-tls（R2-PORT-016）"))
    out.add(CapItem("网络", "WebSocket", "可用（tokio-tungstenite / tauri-plugin-websocket）",
        "可用：真机连上服务端", "app",
        "HuLa 真机 2026-12-06：应用自身日志 `[RustWS] WebSocket 连接初始化成功`（IPC 往返正常）",
        "应用自身日志在沙箱（`files/logs/`），hilog 里没有前端 console，取证要走文件"))

    // ===== 系统交互 =====
    out.add(CapItem("系统交互", "剪贴板（自动采集）", "可用（clipboard-rs）",
        "不可用：未授权时 `getDataSync()` **静默返回空**；声明 `READ_PASTEBOARD` 直接拒装",
        "limit",
        "EcoPaste 真机 2026-11-21 三步闭环：getChangeCount 1→2→3 但 records=0；声明权限后 " +
            "`9568289 install failed due to grant request permissions failed`",
        "三方应用做不了自动采集；只能做「用户主动粘贴/拖入」（§4-190）"))
    out.add(CapItem("系统交互", "分享", "可用（share 插件）",
        "可用：走 Share Kit（`@kit.ShareKit` 的 SharedData + ShareController.show）弹系统分享面板",
        "app",
        "HuLa 真机 2026-12-06：`systemShare.SharedData({utd:'general.plain-text',content,title})` + " +
            "`controller.show(context,{previewMode:DETAIL,selectionMode:SINGLE})` ⇒ 面板可见弹出（截图：" +
            "华为分享/微信/钉钉/备忘录/蓝牙 + 复制/中转站/打印），value=\"share-kit-opened\"",
        "隐式 Want（sendData）会回 16000019「无匹配目标」；分享一律走 Share Kit"))
    out.add(CapItem("系统交互", "deep link / 协议唤起", "可用（deep-link 插件）",
        "可用：`module.json5` 的 skills 里声明 uris 后，系统按 URI 唤起并完整送达 `want.uri`",
        "app",
        "HuLa 真机 2026-12-06：skills 加 {actions:[ohos.want.action.viewData], uris:[{scheme:'lingquprobe',host:'capability'}]}" +
            "，`aa start -U 'lingquprobe://capability?from=probe'` ⇒ onCreate 落盘的 want.uri 与原文一致",
        "只要 scheme/host 对得上就能唤起；query 参数也原样保留"))
    out.add(CapItem("系统交互", "权限弹窗流", "可用（运行时权限模型）",
        "部分可用：`user_grant` 权限会弹窗；但**安装期**权限不满足会直接拒装",
        "app",
        "EcoPaste 真机：`READ_PASTEBOARD` 在安装阶段被拒（`9568289`）",
        "权限类能力必须先试**安装**、再看运行时（§4-190 判据）"))

    return out.toArray()
}

/** 矩阵统计：可用率 = app / (app + limit)，unknown 不进分母但要点名 */
public func capabilityVerdictOf(items: Array<CapItem>): CapVerdict {
    let v = CapVerdict()
    for (it in items) {
        v.total += 1
        if (it.disposition == "app") {
            v.app += 1
        } else if (it.disposition == "limit") {
            v.limit += 1
        } else {
            v.unknown += 1
        }
    }
    v.tested = v.app + v.limit
    if (v.tested > 0) {
        v.ratePercent = (v.app * 100 + v.tested / 2) / v.tested
    }
    return v
}

/** 一句话口径（报告与界面共用，避免两处各写一套分母） */
public func capabilitySummaryTextOf(v: CapVerdict): String {
    if (v.tested == 0) {
        return "能力位：共 ${v.total} 项，全部未实测——不作结论"
    }
    let r = if (v.ratePercent < 0) { "未测" } else { "${v.ratePercent}%" }
    return "能力位可用率 ${r}（可用 ${v.app} / 已实测 ${v.tested} 项，其中平台限制 ${v.limit} 项；" +
        "另 ${v.unknown} 项未测，不计入分母）"
}

/** Markdown 表格（报告与 `docs/A4能力位矩阵.md` 共用；两边一致性由单测钉住） */
public func capabilityMarkdownRowsOf(items: Array<CapItem>): String {
    var s = ""
    for (it in items) {
        s += "| ${it.domain} | ${it.item} | ${it.windows} | ${it.ohos} | ${it.disposition} | ${it.note} |\n"
    }
    return s
}

/** 落档 JSON（`lingqu/capability/v1`） */
public func capabilityJsonOf(items: Array<CapItem>, projPath: String, generatedAt: String): String {
    let v = capabilityVerdictOf(items)
    let o = JsonObject()
    o.put("schema", JsonString("lingqu/capability/v1"))
    o.put("projPath", JsonString(projPath))
    o.put("generatedAt", JsonString(generatedAt))
    o.put("total", JsonInt(v.total))
    o.put("app", JsonInt(v.app))
    o.put("limit", JsonInt(v.limit))
    o.put("unknown", JsonInt(v.unknown))
    o.put("tested", JsonInt(v.tested))
    o.put("ratePercent", JsonInt(v.ratePercent))
    o.put("summary", JsonString(capabilitySummaryTextOf(v)))
    let arr = ArrayList<JsonValue>()
    for (it in items) {
        let e = JsonObject()
        e.put("domain", JsonString(it.domain))
        e.put("item", JsonString(it.item))
        e.put("windows", JsonString(it.windows))
        e.put("ohos", JsonString(it.ohos))
        e.put("disposition", JsonString(it.disposition))
        e.put("evidence", JsonString(it.evidence))
        e.put("note", JsonString(it.note))
        arr.add(e)
    }
    o.put("items", JsonArray(arr.toArray()))
    return o.toJsonString()
}

/** 落档读侧的整数取值（各命令共用，避免每处自己 match JsonKind） */
public func capIntFieldOf(v: JsonValue, key: String, fallback: Int64): Int64 {
    try {
        let o = v.asObject()
        match (o.get(key)) {
            case Some(x) =>
                match (x.kind()) {
                    case JsonKind.JsInt => return x.asInt().getValue()
                    case _ => return fallback
                }
            case None => return fallback
        }
    } catch (e: Exception) {
        return fallback
    }
}

/** 落档读侧的字符串取值 */
public func capStrFieldOf(v: JsonValue, key: String, fallback: String): String {
    try {
        let o = v.asObject()
        match (o.get(key)) {
            case Some(x) =>
                match (x.kind()) {
                    case JsonKind.JsString => return x.asString().getValue()
                    case _ => return fallback
                }
            case None => return fallback
        }
    } catch (e: Exception) {
        return fallback
    }
}
