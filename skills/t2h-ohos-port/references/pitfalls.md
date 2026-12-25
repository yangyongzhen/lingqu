# 真机踩坑指纹表（现象 → 根因 → 修法）

> 语料：habit-tree《真机部署踩坑记录》（2026-08-22 真机复测沉淀）、《移植实录》5 类坑、
> lingqu `docs/踩坑清单.md`（原 `AGENTS.md` §4，编号不变）。**按报错原文/现象索引**；每条都有真机取证。
> 构建期的问题先查本表第 1-4 条 + 第 13 条，部署期查 5-9，验证查 10-12。

## 构建期

### 1. `cannot find crate napi_ohos` / `mobile_entry_point` 宏展开失败
- **根因**：`[target.'cfg(target_env = "ohos")'.dependencies]` 段缺失。
- **修法**：加 napi-ohos + napi-derive-ohos + openharmony-ability（见 cargo-patches.md 规则 005）。

### 2. 链接期找不到 `-lgcc_eh`（llvm-mingw 环境）
- **根因**：Windows 上默认 GNU 工具链的链接器不适配。
- **修法**：`rust-toolchain.toml` 换 `stable-x86_64-pc-windows-gnullvm`（见 toolchain.md）。

### 3. crates.io 高版本"绕过" patch → OHOS 符号缺失
- **现象**：明明配了 patch，编译还是走官方 tauri/wry。
- **根因**：依赖写 `^2.11` / `^0.56`，crates.io 发了更高版本被解析器选中——patch 只替换精确版本。
- **修法**：钉 `=2.11.5` / `=0.56.0`；wry 还要 `default-features = false`。

### 4. Windows 上 HAP 装配必然失败
- **根因**：tauri CLI 生成 DevEco 工程壳只生成一半（预期行为，不是你的错）。
- **修法**：手工装配——`.so` 放 `gen/ohos/entry/libs/arm64-v8a/`，前端 dist 快照放
  `rawfile`（仅打包用，运行时不读！），hvigor/devecocli 打包。

## 部署期

### 5. `9568322 not trusted app source`（bm install）
- **根因**（三种，先分清再动手）：
  - ① `build-profile.json5` 配的是 **release 签名**（app_gallery 分发 profile，无 device-ids），hdc 直装不信任；
  - ② debug 材料里的 profile 没有**本机 UDID**（设备没注册进团队）；
  - ③ **签 HAP 用的证书 ≠ profile 里绑的证书**——复用云端同名证书时本地 `.cer` 还是更早那张
    （实测：`.cer` 里是 serial `63E51AD2…`(11-01)，profile 里绑的是 `63E51D71…`(11-09)），
    hvigor 用旧证书签、profile 写新证书 → 真机这头才炸，而前面每一环都报"成功"。
    证书以**云端为准**，本地 `.cer` 只是缓存：`sign --auto` 现在会在 ⑥ 之后自检并重下。
- **修法**：① `products.default.signingConfig: "release" → "default"`（上架前改回 release）；
  ② 用 `sign --auto` 把设备注册进 profile；③ 让工具重下 `.cer`；重下仍报就说明
  `.p12` 与证书不是一把钥匙 → `sign --auto --newKeys`（旧材料改名留底）。
  **`9568332` 才是"设备上装着同包名的另一套签名"**，两者处置不同，别混。
  **进阶**：连 DevEco 都不用打开——`~/.ohos/config` 里自动签名材料的 profile 若含本机 UDID，
  把 `signingConfigs` 抄回 `build-profile.json5` 即可（详见 [signing.md](signing.md)）。

### 6. `9568269 install file path invalid`（bm install）
- **根因**：`hdc file send <相对路径>` 会**保留源目录结构**——设备上出现
  `src-tauri/...` 子目录而非 .hap。
- **修法**：**cd 到 HAP 所在目录**再 `hdc file send entry-default-signed.hap <设备目录>/`；
  `bm install -p` 接受目录（目录内所有 hap）。

### 7. `aa start` 报 `10106102`（启动失败）
- **根因**：开发者模式下系统拒绝自动解锁；`power-shell wakeup` 只能亮屏不能解锁，
  模拟上滑对密码/PIN 锁无效。
- **修法**：用户手动解锁后重试（自动化脚本要留这个等待点）。

### 8. `uitest uiInput inputText` 注入异常
- **现象**：对聚焦的**空输入框**有效（中文 OK）；对已有值的 input 追加注入不稳定；
  删除键 keyEvent 67 无效。
- **修法**：先清空再注入；验证探针尽量用"清空+输入"两步。

### 9. cjh / HTTPS 全灭（lingqu 自身工程坑，随包引擎场景）
- **现象**：窗口起、HTTP 通、HTTPS 全灭。
- **根因**：打包时 `*.dll`/so 规则把 vendor 运行时一起忽略了。
- **修法**：gitignore 加例外（`!vendor/cjh/win-x64/*.dll`），SHA256 校验验过再解包。

## 验证期（移植完 ≠ 装上了，装上了 ≠ 是新版）

### 10. 真机始终显示旧界面（**头号坑**）
- **现象**：前端改了、rawfile 同步了、HAP 重打了（BUILD SUCCESSFUL），真机还是旧版。
- **根因**：前端资源编译嵌进 `.so`（`EmbeddedAssets` 对所有 target 生效），**rawfile 是死资源**；
  只同步 rawfile / 只重打 HAP 无效。
- **修法**：重编 `.so` 并复制到 `gen/ohos/entry/libs/arm64-v8a/`。
- **验证指纹**：grep `.so` 二进制里的 **AssetKey**（vite 产物文件名明文，如 `ui-<hash>.js`）：
  `python3 -c "print(b'ui-XXXX.js' in open('libgrove_lib.so','rb').read())"`
  新文件名在 = 嵌了最新 dist；资源内容是压缩存储，明文 grep HTML 搜不到。

### 11. HAP 内 rawfile 死资源
- **验证**：解包 HAP `any('rawfile' in n for n in zipfile.ZipFile(hap).namelist())`——
  rawfile 可作为打包快照存在，但**运行时不读**，不要往里同步东西当"兜底"。

### 12. 版本号不变（同坑 10 的另一种表现）
- **机制**：真机设置页 vX.Y.Z 来自 tauri `getVersion` → `.so` 内嵌 dist 版本。
- **唯一版本源**：`gen/ohos/AppScope/app.json5`；改版本后 npm build 会同步链，
  但 **.so 必须重编**（version.ts 变 → dist hash 变 → .so 内嵌变）。
  看到旧版本号 = .so 未更新。

## 诊断证据链（panic / 白屏排查顺序）

1. **panic.log**：Rust panic 落在数据目录 `/data/storage/el2/base/files/panic.log`
   （hilog 不捕获 Rust stderr——**没有 panic hook 就永远拿不到崩溃证据**，
   注入见 SKILL.md 第 5 步）。
2. **ArkWeb console**：前端报错走 WebView 控制台；连不上调试器时靠页面错误计数
   （lingqu 的 `ui_report.errorCount` 思路）。
3. **hilog**：系统侧（ArkTS/ability 生命周期）有效；Rust 侧无效。
4. **白屏**：先查 `custom-protocol` feature（缺了加载 devUrl localhost:5173），
   再查 AssetKey 指纹（.so 旧），再查 withGlobalTauri。

## 构建期补充（日志串对号，别猜）

### 13. `pkg-config has not been configured to support cross-compilation` 有两种归因
- **现象**：交叉编译死在某个 `-sys` crate 的 build script。**这一句本身不告诉你是谁**。
- **判据**：看**紧随其后的 `failed to run custom build command for \`<crate> v<ver>\``**：
  - `glib-sys` / `gtk-sys` / 其它 GTK 系 → wry/tao 还是 registry 版本，拉进了桌面依赖链
    → 重跑 `t2h:port`（R2-PORT-006 patch 掉 wry/tao）即根除；
  - `openssl-sys` → **不是 GTK 问题**。根因是 `reqwest` 没关默认特性（`default-tls` → native-tls）。
    修法见 `cargo-patches.md` 的「`reqwest` 忘了关默认特性长什么样」，工具侧是
    **R2-PORT-016**（重跑 `t2h:port` 自动改）+ 指纹 **FP-021**。
- **别做的事**：给交叉编译配 `PKG_CONFIG_ALLOW_CROSS`、装宿主 OpenSSL、`OPENSSL_DIR` 指过去——
  目标平台没有 OpenSSL。这条死路会白烧整轮预算（2026-11-08 note-gen-2 实测）。
- **自查**：`cargo tree --target aarch64-unknown-linux-ohos -i openssl-sys` 应为空。

### 14. 接了 Picker 却"下载到一半才失败" / "点了不弹框"
两种表现，同一族根因，处置都在 `native-ui-bridge.md`：

- **点了不弹框**：`verify` 判 pass（Rust 分支调了桥）但真机没反应 ⇒ 多半是 ArkTS 侧
  `__ohos_dispatch` 里没有同名 `cmd` 分支，或者 `.ets` 的符号压根没导入——
  **`cargo build` 与交叉编译都不检查 `.ets`**，只有 `lingqu-cli hap`（hvigor）会查。
- **下载到一半 EACCES / 建目录失败**：Picker 返回的是 `file://docs/...` **uri**，
  授权只在 uri 通道上生效，**不覆盖 `std::fs` 的裸路径读写**。选目录必须由 Rust 侧探可写
  （建目录 + 探针写 + 删探针），不可写回落沙箱 `files/downloads` 并把真实落点交回界面。

### 15. `use openharmony_ability::…` 报 E0432 unresolved import
- **现象**：写桥时 `error[E0432]: unresolved import \`openharmony_ability\``（交叉编译期）。
- **根因**：多数 Tauri OHOS 工程对 `openharmony-ability` **只有 `[patch]` 段，没有直接依赖**
  （它是 tauri fork 的内部依赖）。`[patch]` 只改来源，**不等于把 crate 加进你的依赖图**。
- **修法**：改走 tauri 的转出 —— `use tauri::ohos::openharmony_ability::get_main_thread_env;`
  （同一个 crate、同一个 rev，无需动 Cargo.toml / Cargo.lock）。指纹 **FP-022**。

### 16. `Downloading crates ...` 卡十几分钟 / `spurious network error`
- **现象**：`cargo build` 长时间没有任何输出，界面可能已报"停滞"；也可能是
  `warning: spurious network error (N tries remaining): [28] Timeout was reached
  (Operation timed out after 302571 milliseconds with 0 bytes received)`。
- **判据**（三条一起看，别只盯界面）：`rustc.exe` **一个都没起**、cargo 累计 CPU 几乎为 0、
  `registry/cache` 大小**不涨**，且 cargo 持着到 `146.75.x.x:443`（**Fastly = crates.io CDN**）的连接。
  三条齐了就是网络，**不是**工具挂死、也**不是**代码问题
  （2026-11-19 EcoPaste 实测：卡 **18 分钟**后自己通了，期间一度被判成工具故障）。
- **修法**：配国内镜像——`R2-PORT-008` 生成的 `.cargo/config.toml` **默认已带 rsproxy 稀疏索引**
  （`[source.crates-io] replace-with = "cn-rsproxy"` + `sparse+https://rsproxy.cn/index/`）；
  老工程手配 `[source.*]` 或设 HTTP 代理。指纹 **FP-024**。
- **两个边界**：① 镜像只覆盖 **registry** 依赖，**git 依赖**（从 github 拉 tauri/wry 的 fork）
  不受益，另需 ghproxy / `url.<base>.insteadOf` 或代理；② 已经在跑的 cargo **不会重读配置**，
  改完必须重跑；③ 卡住时**没有**报错文本，光靠指纹接不住"静默卡死"，得靠上面那三条现场判据。

### 17. 「起来即退」：装机/启动都"成功"，进程 10ms 消失且 hilog 无应用侧日志
- **现象**：`hdc install` 回 `install bundle successfully`、`aa start` 回 `ability started`，
  但 `ps -ef` 里没有进程、`uitest dumpLayout` 只有 `com.ohos.sceneboard`、**hilog 一条应用日志都没有**、
  沙箱里的 `panic.log` 也不更新。**别把"装机成功 / 启动成功"当成"跑起来了"。**
- **为什么什么都没留下**：崩在 `run()` 里但**早于 `setup`**（插件初始化阶段），
  而 `eprintln` 在鸿蒙不进 hilog、setup 里的 panic hook 也来不及装。
- **第一步永远是**：在 `run()` **第一行**装一个**不依赖 `App`** 的早期 panic hook，写
  `/data/storage/el2/base/files/panic-early.log`（hdc 可直接 `file recv` 取回）。
  装上它就一次抓到原因，否则只能猜。
- **两个已实测的真凶**（2026-11-19 EcoPaste）：
  | 真凶 | 原文 | 修法 |
  |---|---|---|
  | `tauri-plugin-log` 的 `TargetKind::LogDir` 在鸿蒙建目录 EPERM | `PluginInitialization("log", "Operation not permitted (os error 1)")` | 鸿蒙下改 `TargetKind::Folder` 指向 `/data/storage/el2/base/files/logs` |
  | `app_local_data_dir()` **不报错**却返回桌面风格 `/storage/Users/currentUser/.local/share/…` | 应用日志：`window state store initialization failed: … Operation not permitted` ⇒ setup `Err` ⇒ 退出 | 鸿蒙下**不信返回值**，固定落 `/data/storage/el2/base/files` |
- **判据**：`Err` 与"成功返回一个不可写路径"是**两种失败**——只兜 `Err` 兜不住后者（§4-38 同族）。
- **验收**：进程常驻 + `dumpLayout` 里有自己的 bundleName + **截图看得见界面**（三样缺一不算跑起来）。

### 18. `no method named center/decorations/maximizable…`：fork 里方法在，但被 `cfg(desktop)` 门控
- **现象**：`WebviewWindowBuilder` 上一串方法报"不存在"，可你在 fork 源码里 `grep "pub fn center"` **明明有**。
- **判据**：看它落在**哪个 `impl` 块**——`crates/tauri/src/webview/webview_window.rs` 里
  `#[cfg(desktop)]` 的 impl 从 446 行起（`center` / `maximizable` / `minimizable` / `focused` /
  `decorations` / `always_on_top` / `skip_taskbar` / `shadow`），非门控 impl 在 814 行起
  （`title` / `inner_size` / `min_inner_size` / `resizable` / `visible` / `focusable`）与 914 行起
  （`accept_first_mouse` / `transparent` / `disable_drag_drop_handler`）。
- **改法**：按门控拆链，鸿蒙侧保留可用方法：
  ```rust
  let builder = WebviewWindowBuilder::new(..).title(..).inner_size(..).resizable(false);
  #[cfg(not(target_env = "ohos"))]
  let builder = builder.decorations(false).shadow(false).skip_taskbar(true).center();
  #[cfg(target_env = "ohos")]
  let builder = builder;
  ```
  同类：`WebviewWindow::cursor_position` → OHOS 版函数直接 `Ok(None)`；`set_always_on_top` → no-op。
- **别做**：把整段删掉改桌面行为（那会让桌面端回归）；也别改 fork 源码（换环境就丢）。

### 19. 签名：**优先自签名**；`11014003 Init keystore failed` 是什么意思
- **首选（也是默认路径）**：`lingqu-cli sign --login`（浏览器授权一次）→
  `lingqu-cli sign --auto --path .` ——自动拿证书、生成**含本机 UDID** 的 debug profile 并写回
  `signingConfigs`，不需要 DevEco。之后 `hap` 出 `signed=true`，`deploy` 能装。
  **能自签名就自签名**：复用别工程的材料会把应用装成**别人的包名**，验收时不成立。
- **离线/CI 兜底才考虑复用本机已有材料**（且必须标注"这是本地验证手段，不是交付路径"）：
  ① profile 按 `bundleName` 签发、`device-ids` 必须含本机 UDID
  （`grep -l "<UDID>" ~/.ohos/config/*.p7b` → `grep -ao "bundle-name[^,]*"`）；
  ② 目标工程 `AppScope/app.json5` 的 bundleName 改成该材料的包名、**`versionCode` 抬高**（否则判降级）；
  ③ 抄 `signingConfigs` 整块（含密文 `storePassword`/`keyPassword`）并确认 `products[].signingConfig` 指向它。
- **`11014003 Init keystore failed`** = **口令密文与 `.p12` 不配套**（或这组密文已失效）。
  正确处置是 `sign --auto --newKeys` 换一套自己掌口令的材料；**别猜口令、别改密文、别反复重下证书**。
- 相关：`00303074` 包名与 profile 不一致、`9568322` 设备不信任该证书（见 `signing.md` 与 FP-018/FP-023）。

### 20. crate 级版本漂移：插件与 fork 版 tauri 对不上（不是编译参数问题）
- **现象**：`error[E0609]: no field 'appimage' on type 'Env'`，位置在 registry 里的
  `tauri-plugin-updater-2.10.1/src/lib.rs` —— 因为鸿蒙的 `target_os` 也是 `linux`，
  插件把 Linux 专属分支编进来了，而 OHOS fork 的 `Env` 没有 `appimage` 字段。
- **修法**：**vendor 一份插件并按 `not(target_env = "ohos")` 收窄那几处 cfg**，
  用 `[patch.crates-io] tauri-plugin-updater = { path = "vendor/…" }` 挂上；
  或在鸿蒙侧直接不引入该插件（`cfg(not(target_env = "ohos"))` 的门控依赖）。
- **同类**：`rfd` 的 build script panic（`You need to choose at least one backend: gtk3 or xdg-portal`）
  ⇒ 鸿蒙侧不要引入依赖 rfd 的插件（如 `tauri-plugin-dialog`），改用 ArkTS 文件选择桥接。


### 21. 装上了、启动了，但**进程秒退 / 全黑 / 白底转圈**——按 `startup-and-first-screen.md` 走

这三件事在鸿蒙上是**连着的**，修好一个会掉进下一个（2026-11-22 dbx 真机，四轮读数）：

| 现象 | 根因 | 一句话处置 |
|---|---|---|
| `exit with signal:6`，hilog 无应用输出，沙箱连 `panic.log` 都没有 | `panic="abort"` + `install_panic_hook(app)` **装得太晚/从未调用** | `run()` 第一行装**只依赖 std** 的早期 hook，落 `panic-early.log` |
| `Failed to prepare app data dir: PermissionDenied` | `dirs::data_dir()` 在鸿蒙返回桌面口径路径，建目录 EPERM；**这段跑在构造 `Builder` 之前**，`app.path()` 的修复覆盖不到 | `cfg(target_env="ohos")` 时把默认数据目录定死 `/data/storage/el2/base/files` |
| `a webview with label 'main' already exists`（SIGABRT） | 窗口配置**不写 `label` 时默认就是 `main`**，与 ability 默认页抢同一个 | 窗口 `label` 改成非 `main`（跑通样本 EcoPaste 用 `clipboard`） |
| 全黑 / 白底+图标+转圈 | ①清空 `app.windows` ⇒ 没人导航前端；②`defaultPage:false` ⇒ `SetUIContent timeout` | 建窗 + `defaultPage:true` + label 非 `main`；`visible` 默认 `true` |

**取证铁律**：应用沙箱对 `hdc shell` / `hdc shell -b` 一律 `Permission denied`，
**只有 `hdc file recv -b <bundle> <远端> ./本地` 能读**（它报 `no such file` 才是文件真不存在）。

**判据**：①「应用图标 + 转圈」不是"界面出来了"，`SetUIContent timeout` 才是没加载的硬证据；
②**非空版面树 ≠ 有内容**（ArkWeb 内容不在无障碍树，那棵树可能只有 `XComponent`/`NodeContainer`）——
判界面**看截图**，判存活**看进程**，判加载**看 `OnPageEnd`/`SetUIContent`**；
③ 每轮至少取**两处读数**（panic 计数 + 截图），单看一处必误判。

完整四轮读数与可复制代码见 [`startup-and-first-screen.md`](startup-and-first-screen.md)。

### 22. `deploy` 报 `pageLoaded=false` / `verify` 的 `launch=unknown` 但截图界面正常，`hilog -x | grep OnPageEnd` 恒为 0（2026-12-26 note-gen 真机）

- **现象**：真机界面正常渲染（截图确认），`deploy` 落档 `pageLoaded=false`、`verify` 的 `launch` 记 `unknown`，
  事后 `hdc shell "hilog -x | grep OnPageEnd"` 一条都搜不到；但**实时流** `hdc shell "hilog | grep OnPageEnd"` 能抓到 `OnPageEnd httpStatusCode:200`。
- **根因**：新 HAP 正常渲染后 `scheme_handler` 的 DEBUG 日志（90+ 请求）形成洪峰，**1 秒内冲爆默认 512KB 的 app 缓冲**（`hilog -g` 可见），
  把最早的 `OnPageEnd 200` 整组 `nweb_handler_delegate` 行挤掉。`hilog -Q pidoff/domainoff` 关流控无效；`hilog -G 16M -t app` 临时扩缓冲可复现（`hilog -x` 又能搜到）——不是 ArkWeb 不打日志、也不是补丁抑制。
- **修法**：页面加载证据别用事后 `hilog -x` 快照，改**设备端过滤流落文件**自采（写出的瞬间即落盘，不受缓冲淘汰影响）：
  **`aa start` 之前**执行 `hdc -t <serial> shell "sh -c 'hilog -r; rm -f /data/local/tmp/lingqu_page_evidence.log; timeout 30 hilog -e OnPageEnd > /data/local/tmp/lingqu_page_evidence.log 2>&1 &'"`，
  启动后 `hdc -t <serial> shell "cat /data/local/tmp/lingqu_page_evidence.log"`：有 `OnPageEnd httpStatusCode:200` 即已加载完成；把命中行**计入诊断文件** `.lingqu/deploy/<工程>.log` 的 `[page-evidence]` 小节（lingqu 0.39.245 起 `deploy` 已内置该采集）。
  临时对照：`hilog -G 16M -t app` 扩缓冲能验证同一行，但它是**持久配置**，实验完恢复 `512K` 并确认流控 enabled。
- **细节**：见 [`startup-and-first-screen.md`](startup-and-first-screen.md) §2「`pageLoaded=false` 的第二类假阴性」；本仓踩坑见 `docs/踩坑清单.md` #306。

## 白屏 / 起来即退（0.39.180 起查，0.39.184 修正归因）

**先别信 `Name mismatch`**：hilog 的 `MMG: app module: Name mismatch: default/<A> != default/<B>`
**是告警不是致命**——同一份能跑的 `.so` 也照报（华为自家应用都报），换上它应用照样起得来。

**正确的三步**
1. **隔离**：把上一版能跑的 `.so` 换进 `gen/ohos/entry/libs/arm64-v8a/` 重装配装机。
   能跑 ⇒ 问题在**新编的 `.so`**；不能跑 ⇒ 才查 HAP/ArkTS/配置/签名。
2. **打点**：在真正被执行的入口（`mobile_entry_point` 所在函数）第一行与 builder/setup 各步落 beacon，
   **必须先 `create_dir_all`**——新装应用的 `/data/storage/el2/base/files` 可能不存在，
   `OpenOptions::create` 不建父目录 ⇒ 静默写失败，"没有 beacon 文件"会被误读成"入口没跑"。
3. **读**：`hdc file recv -b <bundle> files/beacon.log`（三方 shell 读不到沙箱，别用 `cat`）。

**判据**：`ps -A | grep <bundle>` 有主/render 两进程 = 真的起来了；`OnPageEnd httpStatusCode:200` = 页面渲染完成
（verify 0.39.181 起按这条卡）。

## `.so` 一加载就 abort（2026-12-06，HuLa 白屏真因）

**现象**：装机后进程立刻死（`appspawn: … exit with signal:6`），入口函数第一行都没执行（beacon 无文件）；
`.so` 体积比上一版能跑的大/小近 1 MB；hilog 里只有一条普通的 `Name mismatch` **告警**（干扰项，能跑的那份也报）。

**判据（30 秒）**
```bash
grep -n "^\[" src-tauri/Cargo.toml     # 看段顺序
```
`[dependencies]` 之后、下一个 `[target*]` / `[features]` / `[patch*]` 之前**不该**再出现
`[target...dependencies]`。出现了就是它：TOML 的 section 一直延续到下一个段头，后面的普通依赖会被划进
"非鸿蒙"作用域，鸿蒙侧少编一批 crate。

**处置**：把该段整体移到所有普通依赖之后（与 android/ios 那几个 target 段并列），重编即可。
`port` 会以 **R2-PORT-019** 报出位置与后果。实测：错误布局 43,044,752 B、正确布局 42,209,208 B，
后者真机 `ps -A` = 2 进程。

## GTK 族错误（glib / atk / gdk / pango / cairo-sys）：`tauri-plugin-dialog` 的 rfd 拖进来的（2026-12-06 实测）

**现象**：`cargo build --target aarch64-unknown-linux-ohos` 报一串
`failed to run custom build command for glib-sys / gobject-sys / atk-sys / gdk-sys / pango-sys / cairo-sys-rs`
外加 `pkg-config has not been configured to support cross-compilation`。
**别照着旧建议去 patch tauri/wry/tao**——这条链跟它们无关。

**判据（秒级）**
```bash
cargo tree --target aarch64-unknown-linux-ohos -i glib-sys
```
真链：`glib-sys ← atk-sys ← gtk-sys ← rfd ← tauri-plugin-dialog ← 工程`。

**两个反直觉点**
1. `rfd` 自己不默认 GTK（`default = xdg-portal / wayland / async-std`），是**插件**的 `default = ["gtk3"]`
   打开的 ⇒ `default-features = false` 要写在**插件**上；写在 `rfd` 上反而拉 `ashpd → zbus → D-Bus`。
2. 就算关掉后端也编不过：`rfd/build.rs` 强制二选一
   （`You need to choose at least one backend: gtk3 or xdg-portal`），两条在鸿蒙都不通。

**它为什么会被编进来**：插件把 rfd 声明在 `[target.'cfg(any(macos, windows, linux, …))'.dependencies]`，
而**鸿蒙 `target_os` 就是 `linux`**；源码里 rfd 只在 `#[cfg(desktop)]` 用（鸿蒙走 `#[cfg(mobile)]`），
**但 cargo 不认 rustc cfg，依赖照样进图**。

**处置（方案 B，已在 HuLa 验证到 GTK 消失 + 交叉编译通过）**
1. 依赖挪进 `[target.'cfg(not(target_env = "ohos"))'.dependencies]`；
2. `.plugin(tauri_plugin_dialog::init())` 拆出链外（链式 builder 上不能贴 `#[cfg]`），
   用 shadowed `let builder = …` + `#[cfg(not(target_env = "ohos"))]`；
3. 鸿蒙侧注册**同名 shim**（`Builder::new("dialog")` + `open`/`save`/`message`）顶住 `plugin:dialog|*` 的 IPC 名；
   接上 ArkTS `DocumentViewPicker` 才算真可用，在那之前登记为平台限制；
4. `build.rs` 用 **`CARGO_CFG_TARGET_ENV`** 判断目标（`#[cfg(target_env)]` 在 build script 里指宿主！），
   ohos 下设 `tauri_build::Attributes::new().plugin("dialog", InlinedPlugin::new().commands(&["open","save","message"]))`，
   否则 capabilities 里的 `dialog:allow-*` 会报 `Permission … not found`；
5. 同一族：被 `R2-PORT-018` 移出鸿蒙的 `mic-recorder`，注册处也必须 cfg 门控（否则 `E0433`）；
   `#[cfg(mobile)]` 的插件块要写成 `#[cfg(all(mobile, not(target_env = "ohos")))]`。

**更好的根治**：给 `tauri-plugin-dialog` 提 PR，把 `rfd` 放到 `cfg(not(target_env = "ohos"))` 或可选 feature 后面——
那样所有工程都不必再写 shim。

## 桥"写好了、编过了"，真机上一个日志都没有（2026-12-06 实测，两处叠加）

**现象**：`.so` 里连自己的特征字符串（如 `dialog-result.json`）都 `grep -ac` 不到；应用装机后行为"什么都没发生"。

**成因 A：装进了死代码。** 把 `install_xxx(...)` 插在 `run()` 里的 `setup_desktop()`，
而鸿蒙走 `#[cfg(mobile)] setup_mobile()`（`desktop = !mobile`，鸿蒙 `mobile = true`）⇒ 整段模块没人调用，
**LTO 直接删掉**。判据：`grep -ac "<特征串>" libxxx.so` 得 0 就别装机了，先查安装点是不是真入口。

**成因 B：两边算的沙箱目录不是同一份。** HarmonyOS 5 的应用 filesDir 是
`/data/storage/el2/base/haps/entry/files`，不是 `/data/storage/el2/base/files`；
Rust 侧凭印象写死一处、ArkTS 用 `this.context.filesDir` 写另一处 ⇒ 结果文件永远读不到，且**不报错**。

**处置**：① 安装点在真正被调用的入口；② 沙箱目录**由 ArkTS 随 ack 回传**
（`{"ok":true,"pending":true,"dir":this.context.filesDir}`），Rust 按它拼路径，**不许各写一份**；
③ 沙箱 `hdc shell` 读不到（`Permission denied`），要取文件用 `hdc file recv -b <bundle> <绝对路径>`，
拿不准路径就同时 `println!` 到 stdout（鸿蒙下进 hilog）当证据。

## 鸿蒙"黑屏但不崩"：`super.onWindowStageCreate` 之前别调会抛异常的 API（2026-12-06 实测）

**现象**：应用起来 0.5 s 后是**纯黑**（截图只有底部手势条），**不崩**、日志无报错、`OnPageEnd` 全量 0。

**判据**：hilog 里 `WMSLayout … uiContent is nullptr` ⇒ 窗口建了但 `loadContent` 从未调用。

**根因**：`EntryAbility.onWindowStageCreate` 里写了

```ts
this.uiCtx = window.getUIContext();   // webview 模式抛异常
super.onWindowStageCreate(windowStage);   // ← 永远执行不到
```

`onWindowStageCreate` 是 `async`，异常被吞 ⇒ 不崩不打日志 ⇒ 只有黑屏。删掉该行（`uiCtx` 大多没用），
同一份代码立刻渲染出首页。已做成规则 **R2-PORT-021**（幂等注掉 + `.bak` + 可回滚）。
`UIContext` 一律在 `super` **之后**取；`super` 之前只放绝不抛的调用。

## "启动即 signal:6" 要分清「应用自己 exit」与「原生崩溃」（2026-12-06 实测）

- `si_code(-6)` = `SI_TKILL` ⇒ 自我 abort；
- 栈里出现 **`libappspawn_helper(exit+144)`** ⇒ **应用主动 `std::process::exit()`**，不是库崩；
- 拿栈的可行通道：**`hdc bugreport <文件>`** 会把 faultlog **正文**导出（文本，不是 zip），
  里面就有 `cppcrash-<bundle>-<时间戳>.log` 的完整栈（`hdc shell cat /data/log/...` 是读不到的）；
- 再把致命分支的错误**写进沙箱文件**（日志插件此时常常还没起来），逐个拿到真因。
  本轮就是这么挖出三连环：`failed to initialize plugin \`http\``（EPERM）→ `\`log\``（LogDir 不可写）→
  `Failed to load configuration: resource not find: unknown path`（配置走 `resource_dir()`）。

## 一轮里同时出现"改了没生效 / 构建失败还是装上了 / 代码在产物里但没触发" = 链路假绿

1. **`[patch.crates-io]` 静默不生效**：`Cargo.lock` 还锁着别的版本时只有一句
   `warning: patch … was not used in the crate graph`。判据：`grep -A1 'name = "<包>"' Cargo.lock`，
   必要时 `cargo update -p <包>`；
2. **`hap` 在 `cargo build` 失败时仍用旧的 `.so` 打包**，`deploy` 照样报 `installed/started=true`
   ⇒ 每次验证先确认 `[build=0]` 且产物 mtime 变新；
3. **代码在 `.so` 里 ≠ 有人在调它**：`grep -ac "<特征串>" libxxx.so` 命中只说明编进去了，
   还要 `grep -n` 调用点（本轮隔离实验误删了 `install_dialog_driver(...)` 的调用，白查好几轮）。

## 能力位实测的两个"看着像坏了、其实不是"（2026-12-06 HuLa 真机）

- **`DocumentSavePicker.save()` 返回空数组、不弹窗**：同一条桥的 `select()` 正常，`save()` 直接 resolve 空
  且 **catch 不触发**（没有异常可看）。判据：`{ok:false, paths:[]}` + `value` 空 + 同刻截图无保存框。
  别因"选择器能用"推断"保存器能用"；先对照官方 sample 查 `DocumentSaveOptions`。
- **`notificationManager.publish()` → `{"code":1600004}`**：那是**本应用通知开关未开**，不是能力缺失。
  让用户去设置里打开（或 `requestEnableNotification()`），**banner 真出现**才算 `app`。

> 这两条都属"实测受阻但有明确原因"：能力位处置仍记 `unknown`，note 里写清卡点——
> **别把"没测通"写成"不可用"**（limit 要的是"鸿蒙做不到"的证据，不是"我没搞定"）。

## 能力位实测的四个正反例（2026-12-06 HuLa 真机，都是"一行参数"或"一个 kit"的事）

| 能力 | 结论 | 关键 |
|---|---|---|
| 保存对话框 | **可用** | `DocumentSaveOptions` 必须给 `fileSuffixChoices`；缺了 save() 会**静默返回空、不弹窗**（catch 也不触发） |
| 系统通知 | **可用** | 先 `requestEnableNotification()` 再 `publish()`；裸 publish 回 1600004（开关未开）。活动通知数 `getActiveNotificationCount()` = 1 才算活 |
| keychain | **可用** | 用 `@kit.AssetStoreKit` 的 `asset.add`/`asset.query`（不是 huks）；Alias/SECRET 经 `util.TextEncoder` 转 Uint8Array |
| 分享 | **可用**（0.39.197） | 改用 Share Kit：`@kit.ShareKit` 的 `SharedData` + `ShareController.show` ⇒ 面板可见弹出；隐式 Want（sendData）会回 16000019 |
| deep link | **可用**（0.39.197） | `module.json5` 的 skills 加 `uris`，`aa start -U` 唤起后 `onCreate` 落盘 `want.uri` 核对 |
| 音频播放 | **可用（需换桥）**（0.39.197） | ArkTS `AudioKit` 的 `createAudioRenderer` + `start()` 到 `state=2`；Rust 的 alsa/cpal 在鸿蒙落地不了 |
| 录音 | **可用（需权限+换桥）**（0.39.198） | 声明 MICROPHONE + `requestPermissionsFromUser`（用户点允许）后 `createAudioCapturer` 到 `state=2`；无权限回 6800301 |
| 相机 | **可用（需权限+桥）**（0.39.199） | `@kit.CameraKit`：`createCameraInput()` **同步**返回，`open()` 才是 Promise；需 CAMERA 权限。实测 devices=2、open 成功 |
| 全局快捷键 | **可用**（0.39.201） | 事件名 `hotkeyChange`；键码必须取自 KeyCode 枚举（`CTRL_LEFT=2072`+`F1=2090`，自造值回 **401**）⇒ `hotkey-registered` |
| 截屏/录屏 | **平台限制**（0.39.198 坐实） | 声明 `CAPTURE_SCREEN` ⇒ 安装被拒 **9568289**；不声明则 `screenshots→nix` 编不过。**验完要撤掉声明** |

> 判据统一：**能截到画面 / 能读到活动状态**才算 `app`；只"publish 返回 ok""save 没报错"都不够。

## 探针/回投链路的两个坑（2026-12-06）

- **同步 ArkTS 分支在 ack 之前就写好结果** ⇒ `wait_result` 若"先删再等"，会把唯一的结果删掉、然后 120s 超时。
  判据：日志里 `pre_exists=true` 却读不到内容。处置：结果名带运行唯一 `tag` + **不要预删**。
- **日志只在结尾写** ⇒ 中途读到的永远是上一轮内容，会误判"改动没生效"。处置：边跑边写（append），
  并在开头先删旧日志；`+14s` 读到 `start tag=…` 才说明本轮真的起来了。
