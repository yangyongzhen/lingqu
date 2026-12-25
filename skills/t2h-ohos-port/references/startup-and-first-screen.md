# 启动与首屏：四条连着的坑（一次踩全，2026-11-22 dbx 真机实测）

> **什么时候读这篇**：应用"装上了、也启动了"，但
> ① 进程秒退（`SIGABRT`、hilog 无应用输出）；② 界面全黑；③ 白底 + 应用图标 + 转圈一直不动。
> 这三件事在鸿蒙上是**连着的**，修好一个会掉进下一个。按本文顺序排查，别跳。

---

## 0. 先拿证据：没有证据不要猜（本轮前两次推断都是错的）

| 想确认的事 | 命令 | 判据 |
|---|---|---|
| 进程是不是还活着 | `hdc shell "ps -ef \| grep <bundle> \| grep -v grep"` | 有行 = 活着；**`deploy` 的 `started=true` 不算**（只说明 ability 被拉起过） |
| 是不是前台 | `hdc shell "aa dump -l" \| grep -A3 <bundle>` | `state #FOREGROUND` |
| 界面有没有内容 | `hdc shell "snapshot_display -f /data/local/tmp/x.jpeg"` + `file recv` | **截图**才是判据；版面树不算（见 §4） |
| 崩没崩、崩在哪 | `hdc file recv -b <bundle> /data/storage/el2/base/files/panic-early.log ./pe.log` | 条数是否增长；消息里带 `file:line` |
| 页面加载过没有 | `hdc shell "hilog -x" \| grep -E "OnPageEnd\|OnPageBegin\|loadUrl\|SetUIContent"` | 一条都没有 = **从未加载** |

**取证通道铁律**：应用沙箱对 `hdc shell` / `hdc shell -b` 一律 `Permission denied`；
**只有 `hdc file recv -b <bundle> <远端> ./本地` 能读**。它报 `no such file` 才是"文件真的不存在"，
这条差别正好用来判"panic hook 到底有没有写盘"。

---

## 1. 起来即崩（SIGABRT），且**零线索**

### 现象
`appspawn … exit with signal:6`；hilog 里一行应用侧输出都没有；沙箱里连 `panic.log` 都没有。

### 根因（两条叠一起）
1. 工程通常 `panic = "abort"` ⇒ 任何 panic 都是 SIGABRT、没有栈；
2. `install_panic_hook(app)` 这类**依赖 `tauri::App`** 的 hook 装得太晚——插件初始化阶段 panic 时它还没装，
   于是**什么都不会落盘**。

### 处置（顺序别换）
1. 在 `pub fn run()` **第一行**装一个**只依赖 std** 的早期 hook，落 `<沙箱>/panic-early.log`：
   ```rust
   fn install_early_panic_hook() {
       #[cfg(target_env = "ohos")]
       let path = std::path::PathBuf::from("/data/storage/el2/base/files/panic-early.log");
       #[cfg(not(target_env = "ohos"))]
       let path = std::path::PathBuf::from("panic-early.log");
       std::panic::set_hook(Box::new(move |info| {
           use std::io::Write;
           let bt = std::backtrace::Backtrace::force_capture();
           let _ = std::fs::OpenOptions::new().create(true).append(true).open(&path)
               .and_then(|mut f| f.write_all(format!("[panic-early] {info}\n{bt}\n----\n").as_bytes()));
       }));
   }
   ```
2. 重编、部署，再用 `hdc file recv -b` 取日志——**第一次就能看到真因**（本轮就是靠它两次定位）。

---

## 2. 崩溃真因 A：数据目录 EPERM（`Failed to prepare app data dir`）

### 现象
```
[panic-early] panicked at src/lib.rs:NNNN:
Failed to prepare app data dir: Os { code: 1, kind: PermissionDenied, message: "Operation not permitted" }
```

### 根因
`dirs::data_dir()` 在鸿蒙返回**桌面口径**路径（`/storage/Users/currentUser`），拼上包名后
`prepare()` 里的 `create_dir_all` 一律 EPERM。
**关键时序**：这段代码跑在**构造 `Builder` 之前**，那时还没有 `App`，所以"在 setup 里用
`app.path().app_data_dir()` 修过"这件事**覆盖不到它**（见 pitfalls #17）。

### 处置
```rust
#[cfg(target_env = "ohos")]
let default_data_dir = std::path::PathBuf::from("/data/storage/el2/base/files");
#[cfg(not(target_env = "ohos"))]
let default_data_dir = dirs::data_dir().expect("…").join(&context.config().identifier);
```
顺带把 log 插件在鸿蒙的目标从默认的 `TargetKind::LogDir` 换成沙箱 `Folder`
（默认目标里就有 `LogDir`，同样会在沙箱建目录失败——属**预防性**修复，不是本次主因）。

---

## 2.5 崩溃真因 A′：**home 目录** EPERM（`~/.<app>` 建目录，2026-12-15 cc-switch 真机）

### 现象
应用**装得上、起得来、1 秒后消失**：`aa start` 报 `start ability successfully`，8 秒后 `pidof <bundle>` 为空；
`deploy` 落档只有 `pageLoaded=false`（**极容易误判成 §4-295 的白页**，然后去改 `visible` / `url` 白烧轮次）。

### 根因
`dirs::home_dir()` 在鸿蒙返回 `/storage/Users/currentUser`——那是**系统用户目录，应用进程无权写**。
桌面写法把配置放 `~/.<app>`，于是 `create_dir_all` 直接 EPERM ⇒ `setup` hook 返回 Err ⇒
tauri 在 setup 失败处 `panic!`，而这个 panic **跨 ArkWeb/ArkTS 的 FFI 边界展开** ⇒ 进程 SIGABRT
（`panic = "unwind"` 也救不了：跨 FFI 展开一律 abort）。

### 取证（三条判据，缺一不可）
```bash
hdc -t <sn> shell "hilog -x | grep -E 'appspawn|DFX_SignalHandler'"      # exit with signal:6
hdc -t <sn> shell "ls -la /data/app/el2/100/base/<bundle>/files/"        # panic.log 在这里
hdc -t <sn> file recv /data/app/el2/100/base/<bundle>/files/panic.log ./panic.log
```
`panic.log` 里会直接写着 `Failed to setup app: … IO 错误: /storage/Users/currentUser/.cc-switch:
Operation not permitted (os error 1)`。两条死路别走：**hilog 不捕获 Rust stderr**（一行 panic 都没有）；
`/data/log/faultlog/faultlogger/` 对 `hdc shell` 是 `Permission denied`，`hdc smode` 在未 debug 版本上
直接 `Cannot set root run mode`。

### 处置
```rust
pub fn get_home_dir() -> PathBuf {
    // 鸿蒙：home 一律走应用沙箱（与 resolve_app_data_dir 同口径）
    #[cfg(target_env = "ohos")]
    { return PathBuf::from("/data/storage/el2/base/files"); }
    #[cfg(not(target_env = "ohos"))]
    { dirs::home_dir().unwrap_or_else(|| PathBuf::from(".")) }
}
```
- 改 `get_home_dir()` 比逐个改调用点省事：`~` 派生的一整族路径（配置 / 日志 / 数据库 / cache）一次全对上；
- **只读**别的桌面应用配置（`~/.claude` / `~/.codex`）在鸿蒙没有意义 ⇒ 登记 limit、UI 显示「未扫描」，
  别为了它造一个假 home；
- 判据：改完 `build` → `hap` → `deploy` 要 `pageLoaded=true` 且 `pidof` 有值。

> 同族：`dirs::data_dir()` / `dirs::config_dir()` / `dirs::cache_dir()` 在鸿蒙同样返桌面口径路径
> （见本文 §2 的「崩溃真因 A」）。**凡是 `dirs::*` / `$HOME` / `%APPDATA%` 派生出来的写路径，全在嫌疑名单上。**
>
> **2026-12-25 note-gen 真机**：`dirs::data_dir()` 返 `/storage/Users/currentUser/.local/share`（不可写）⇒ tauri 的
> `app_data_dir()` 与 plugin-store / plugin-fs（`BaseDirectory.AppData`）全失败，ArkWeb 控制台报
> `failed to create directory at path: /storage/Users/currentUser/.local/share/<bundle>/article … No such file or directory (os error 2)`
> 与 `Failed to persist editor layout: Operation not permitted (os error 1)` ⇒ `deploy` 的 `consoleErrorCount>0`、verify `launch`/`frontend` fail。
> 修法：`run()` 里 `tauri::Builder::default()` **之前**设 `XDG_DATA_HOME`/`XDG_CONFIG_HOME`/`XDG_CACHE_HOME` 到沙箱
> （`/data/storage/el2/base/files` 及 `.config`/`.cache` 子目录；`dirs` crate 认这三个变量），一次对齐 `app_data_dir`/`app_config_dir`/`app_cache_dir` 一族。
> 另：鸿蒙 PC 上 `/storage/Users/currentUser/appdata/el2/base` 相当于 Windows `%APPDATA%`（用户 2026-12-25 实测可读可写；
> `hdc shell` 看不到 `/storage/Users`，文件管理器「系统 > 应用数据 > el2 > base」可见）；XDG 也可指到这里。

---

## 2.6 页面起来了但界面报错：**ArkWeb 没开 DOM storage**（2026-12-15 cc-switch 真机）

### 现象
`deploy` 报 `pageLoaded=true`、`pidof <bundle>` 有值、`assetDiff.matched` 也正常，
真机上却是**应用自己的错误页**（React 错误边界「界面遇到了问题」/ 空白）。hilog 里能看到：

```
ARKWEB-CONSOLE: "[i18n] Failed to read stored language preference TypeError: Cannot read properties of null (reading 'getItem')"
ARKWEB-CONSOLE: "TypeError: Cannot read properties of null (reading 'getItem')", source: tauri://localhost/assets/xxx-*.js
```

### 根因
**ArkWeb 默认不开 DOM storage**，`window.localStorage` 是 **`null`**（不是空对象、也不是抛 SecurityError）⇒
前端第一处 `localStorage.getItem(...)` 立刻 TypeError，被 React 错误边界接住。
「页面加载完成」≠「界面可用」（§4-63 假绿的现场版）。

### 处置（改哪里很关键）
开关在 **ArkTS 侧**，不在你的 Rust 代码里：ohpm 包 `@ohos-rs/ability` 的
`src/main/ets/webview/DefaultWebview.ets` 里那条属性链

```ts
Web({ src: "", controller: data.controller as web_webview.WebviewController })
  .javaScriptAccess(data?.javascriptEnable)
  .domStorageAccess(true)          // ← 缺这一行就会 localStorage=null
```

- **临时验证**：直接改 `gen/ohos/oh_modules/.ohpm/@ohos-rs+ability@<ver>/…/DefaultWebview.ets`，
  再 `hap` + `deploy`（hvigor 会重编 ArkTS，不需要重编 `.so`）；
- **要可复现**：把该包 vendored 成本地 `file:` 依赖（或换带该属性的版本）——`ohpm install` 会把手改覆盖掉；
- **别在 Rust 里找**：`webview.set_storage`/wry 配置改不到这个开关，白烧轮次。

### 判据
`ARKWEB-CONSOLE` 不再有 `getItem` 报错，且**截图**是正常业务界面。

> **`pageLoaded=false` 的时序假阴性**：`deploy` 只抓 40 行 hilog，页面稍慢时 `OnPageEnd` 还没打出来就判 false。
> 正确顺序是 `pidof <bundle>` → 截图 → 界面正常就**复跑一次 deploy** 取读数，别急着重编 `.so`。
> 反过来也成立：`pageLoaded=true` 不能证明界面可用（本节就是）。

> **`pageLoaded=false` 的第二类假阴性：hilog 缓冲被日志洪峰冲爆（0.39.245）**。
> 新 HAP 正常渲染后，`scheme_handler` 的 DEBUG 日志（90+ 请求的读/写管道）1 秒内就冲爆默认
> **512KB** 的 app 缓冲，把最早的 `OnPageEnd httpStatusCode:200` 整组 `nweb_handler_delegate` 行挤掉——
> 事后 `hdc shell hilog -x | grep OnPageEnd` 恒为 0（`hilog -Q pidoff/domainoff` 关流控也没用），
> 但**实时流** `hdc shell "hilog | grep OnPageEnd"` 能看到它确实打过。
> 别因此重编、更别判「没加载」：改用**设备端过滤流落文件**自采证据（`aa start` **之前**挂，写出的瞬间即落盘）：
> ```bash
> hdc -t <serial> shell "sh -c 'hilog -r; rm -f /data/local/tmp/lingqu_page_evidence.log; \
>   timeout 30 hilog -e OnPageEnd > /data/local/tmp/lingqu_page_evidence.log 2>&1 &'"
> # 然后 aa start，启动后：
> hdc -t <serial> shell "cat /data/local/tmp/lingqu_page_evidence.log"
> ```
> 有 `OnPageEnd httpStatusCode:200` 即页面加载完成，命中行要计入诊断文件
> `.lingqu/deploy/<工程>.log` 的 `[page-evidence]` 小节（deploy 0.39.245 起已内置此采集）。
> 临时对照：`hilog -G 16M -t app` 扩缓冲可让 `hilog -x` 重新看到该行，但这是**持久配置**，实验完恢复 `512K`。

---

## 3. 崩溃真因 B：`a webview with label 'main' already exists`

### 现象
```
[panic-early] panicked at tauri/src/app.rs:NNNN:
Failed to setup app: error encountered during setup hook: a webview with label `main` already exists
```
panic 栈里会出现 ArkUI 的 `PipelineContext::FlushVsync` / `EventRunner::Run` —— 说明是**主线程 UI 管线**里发起的。

### 根因
ability 侧（`EntryAbility extends RustAbility`，`defaultPage: true`）与 tauri 按 `tauri.conf.json`
的 `app.windows` **抢同一个 label**：窗口配置**不写 `label` 时默认就是 `main`**。

### 处置
**给窗口一个非 `main` 的 label**（这是跑通样本 EcoPaste 的做法：它的 label 是 `clipboard`）：
```json
"app": { "windows": [ { "label": "myapp-main", "title": "…", "visible": true } ] }
```
> ⚠️ 别用"清空 `app.windows`"来绕（`context.config_mut().app.windows.clear()`）——
> 那会让 tauri **根本不建窗**，于是没人导航前端 ⇒ **全黑**（见 §4）。

---

## 4. 全黑 / 白底转圈：`defaultPage` 与窗口 `label` 是一对开关

### 四种组合的真机读数（缺一条证据就会误判）

| 组合 | 真机表现 | 结论 |
|---|---|---|
| 清空 `app.windows`（不建窗） | 全黑；hilog **无任何页面加载日志**；版面树只有 `XComponent`/`NodeContainer` | 没窗口 ⇒ 没人导航前端 |
| 建窗 + `defaultPage: true` + label 默认 `main` | **SIGABRT**（§3） | 两侧抢同一 label |
| 建窗 + `defaultPage: false` | 不崩，但**白底 + 应用图标 + 转圈**、CPU 恒 0；hilog `SetUIContent timeout, persistentId=N` | **关掉默认页连带关掉了页面加载** |
| 建窗 + `defaultPage: true` + label 非 `main` | **✅ 正常**：进程 + `:<name>:render` 进程都在、`#FOREGROUND`、截图是真实界面 | 两侧各用各的 label |

### 判据（这几条最容易骗人）
- **「应用图标 + 转圈」不是"界面出来了"**；`SetUIContent timeout` 才是没加载的硬证据；
- **非空版面树 ≠ 有内容**：ArkWeb 内容**不在无障碍树**里，`root → ContainerModal → … → XComponent → NodeContainer`
  这棵树**有节点但全是容器**。要看内容只能看**截图**（或用 `uitest` 找可点节点，但 ArkWeb 常找不到）；
- **判"界面好了"要两处读数**：panic 计数（有没有崩）+ 截图（有没有内容）。单看一处必误判；
- `visible: false` + "等 setup 收尾再 `show`"这套桌面写法，在鸿蒙上**不一定成立**——默认就 `visible: true` 更稳。

---

## 5. 把这些固化进工具（lingqu 侧的做法，可照抄）

- `t2h:verify` 的 `launch` 项**不能只看** `started`/`hilogHealthy`：它们是**瞬时**判据
  （`aa start` 成功只说明被拉起过；`crashCount` 读 `/data/log/faultlog/faultlogger` 而三方 shell 读不到 ⇒ 恒 0）。
  正确做法是部署后**隔几秒再取一次"还活着"的证据**（`ps` / `aa dump` / 持续 hilog），把 `alive` 落档。
- 判"有没有界面"要落到**可读内容**（有 `Text`/按钮节点，或截图里有非黑像素），不是"版面树非空"。

---

## 6. 停在启动页：界面不往下走 ≠ 多窗口（2026-12-04 HuLa 真机实测）

### 现象
装上了、进程与 `:render` 都在、`#FOREGROUND`、`OnPageEnd 200`，截图是**应用自己的启动页**
（logo + 进度条 + 「加载右侧面板…」），就是不再往下走；hilog 里没有任何 JS 异常。

### 上一轮的误判
「主窗口在等第二个 `WebviewWindow`（多窗口没打通）」——**错**，白查了一轮。

### 判据：分清"卡 import"与"卡 await"
看那段 loader 的**赋值顺序**。HuLa 的顺序是
`import(组件)` → `setText(最后一段文案)` → `setPercentage(100)` → `await initTask`：
所以**文案已到最后一段、进度已是 100% 却还在转** ⇒ 卡在 init，不是 import、更不是多窗口。

### 取证：hilog 里没有 `console.log`
`hilog -x | grep -iE "JSAPP|console"` 一条都没有 ⇒ ArkWeb 的 `console.log` **不进 hilog**。
能读的是 `plugin-log` 落到沙箱的日志文件：

```bash
hdc file recv -b <bundle> /data/storage/el2/base/files/logs/<name>.log ./app.log
```

HuLa 的读数正好把两件事分开：

```
[INFO][webview:…] [RustWS] WebSocket 连接初始化成功          ← IPC 往返正常
[ERROR][contact_command] Failed to get contact list: 请重新登录  ← init 因未登录失败
```

⇒ 渲染与 IPC 都是好的；**卡在业务初始化需要登录**。

### 处置
业务初始化要登录**不是移植缺陷**（D-020：移植项只认"装得上/起得来/渲染得出"）。
但**首窗路由**是移植该做的事：桌面端登录窗的 URL 就是 `/login`（`createWebviewWindow(label)`
把 URL 拼成 `/<label>`），把启动窗口改到那里，真机就能看到登录页
（`uitest dumpLayout` 读得到 `邮箱/HuLa账号`、`输入 HuLa 密码`、`第三方登录/注册`）。

### 判据清单
- 「进度 100% 还停着」= 卡**后面的 await**，不是白屏/渲染问题；
- 查控制台**先取沙箱日志文件**，别在 hilog 里空翻；
- 托盘优先工程（原始 `app.windows: []`）必须替它决定首窗路由（见 §4-234）；
- 部署后先看 **pid 变化**（`hdc install -r` 不杀进程），再看界面。

---

## 7. 一句话版本

> 先让 panic 能落盘（早期 hook）→ 数据目录在**构造 Builder 之前**就定死沙箱路径 →
> 窗口 label **别用默认 `main`** → `defaultPage` 保持 `true` →
> 判界面一律**看截图**，判存活一律**看进程**，判加载一律**看 `OnPageEnd`/`SetUIContent`**。
