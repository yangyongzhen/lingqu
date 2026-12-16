# 上游回馈：tauri-ohos 栈（openharmony-ability / tauri）

> 对象：Tauri v2 应用迁鸿蒙时踩到的两处**上游栈缺陷**（不是样本工程自己的错）。
> 按 AGENTS §8「上游回馈纪律」按「现象 → 根因 → 复现/证据 → 建议」提 issue。
> 现场样本：`cc-switch` 移植版（bundle `com.ccswitch.desktop`，真机 `5VFUN26310G06052` / HarmonyOS PC）。

## 已提 issue 一览

| # | 仓库 | 标题 | 状态 |
|---|---|---|---|
| 1 | `harmony-contrib/openharmony-ability` | [**#161**](https://github.com/harmony-contrib/openharmony-ability/issues/161) `@ohos-rs/ability@0.4.0-beta.0` 的 DefaultWebview 未开 `domStorageAccess` ⇒ ArkWeb 里 `localStorage` 为 `null` | open（2026-12-16 提） |
| 2 | `yangyongzhen/tauri` | [**#1**](https://github.com/yangyongzhen/tauri/issues/1) OHOS 上 `PathResolver::home_dir()` 返回不可写路径 `/storage/Users/currentUser`，下游 `setup` 写 `~` 直接 EPERM/panic | open（2026-12-16 提） |

> 落点说明：`yangyongzhen/openharmony-ability` 与 `yangyongzhen/tauri` 两个 fork 原本都**关闭了 Issues**
> （API 返回 `Issues has been disabled in this repository`）。
> `@ohos-rs/ability` 是上游项目，所以第 1 条改提到上游 `harmony-contrib/openharmony-ability`（Issues 开着，查无同类重复）；
> 第 2 条是鸿蒙 fork 的 `PathResolver` 问题，在 `yangyongzhen/tauri` 开启了 Issues 后提交（fork 有 admin 权限）。
> （`yangyongzhen/openharmony-ability` 的 Issues 未动。）

---

## 1. ArkWeb 未开 DOM storage ⇒ `localStorage` 为 `null`（openharmony-ability #161）

**现象**：cc-switch 修好启动崩溃后，真机上 `pageLoaded=true` 但前端停在应用自己的错误边界；
hilog 的 `ARKWEB-CONSOLE` 两条同一真因：

```
"[i18n] Failed to read stored language preference TypeError: Cannot read properties of null (reading 'getItem')"
"TypeError: Cannot read properties of null (reading 'getItem')", source: tauri://localhost/assets/disableContextMenu-*.js
```

页面里 `window.localStorage` 是 `null`。

**根因**：ohpm 包 `@ohos-rs/ability@0.4.0-beta.0` 的
`src/main/ets/webview/DefaultWebview.ets` 里 `Web({...})` 属性链只设了
`.javaScriptAccess(data?.javascriptEnable)`，没有 `.domStorageAccess(true)`
（ArkWeb 默认关 DOM storage）。上游 main 的插件化版本
`plugins/webview/src/main/ets/WebviewBuilder.ets:693` 已有
`.domStorageAccess(data.domStorageAccess ?? true)`，但已发布的 `0.4.0-beta.0` 没有；
而 tauri-ohos 模板 `crates/tauri-cli/templates/mobile/open-harmony/entry/oh-package.json5:10`
仍固定 `@ohos-rs/ability: 0.4.0-beta.0` ⇒ 脚手架生成的新工程都会踩到。

**复现**：tauri-ohos 模板工程（默认 `@ohos-rs/ability@0.4.0-beta.0`），前端启动读 `localStorage`；
真机 `hdc shell hilog -x | grep ARKWEB-CONSOLE` 出现 `getItem` 报错；`console.log(window.localStorage)` → `null`。

**建议**（已写进 #161）：0.4.0 线补 `.domStorageAccess(true)` 并发版，或在 WebBuilder / EmbeddedWebBuilder
两处默认打开（与 main 的 `?? true` 对齐）；tauri OHOS 模板同步升级依赖版本。
判据：`hdc shell hilog -x | grep ARKWEB-CONSOLE | grep getItem` 无报错、界面正常。

**本仓当前做法（不等上游）**：把包 vendored 进 cc-switch 工程
`src-tauri/gen/ohos/entry/src/main/ets/vendor/ohos-rs-ability/`（`entry/oh-package.json5` 用
`file:./src/main/ets/vendor/ohos-rs-ability`），补丁打在 `DefaultWebview.ets:56`；
详见 cc-switch 仓 `docs/OHOS-PORT.md` 第三节。2026-12-16 真机复验：删 `oh_modules` 重装后
`hap`（`built=true/errors=0/signed=true`）→ `deploy`（`installed=true/started=true/hilogHealthy=true`）
→ 截图正常（`docs/screenshots/03-verify-vendor.jpeg`），无 `getItem` 报错。

---

## 2. OHOS 上 `PathResolver::home_dir()` 返回不可写路径（tauri #1）

**现象**：cc-switch 装到鸿蒙 PC 后启动约 1 秒进程消失（`appspawn ... exit with signal:6`，SIGABRT）。
应用沙箱 `files/panic.log`：

```
Failed to setup app: ... IO 错误: /storage/Users/currentUser/.cc-switch: Operation not permitted (os error 1)
```

**根因**：`crates/tauri/src/path/desktop.rs:153-154`：

```rust
pub fn home_dir(&self) -> Result<PathBuf> {
  dirs::home_dir().ok_or(Error::UnknownPath)
}
```

`path/mod.rs` 只分 Android / 非 Android，鸿蒙（`target_os = "linux"`、`target_env = "ohos"`）走
`desktop.rs`；`dirs::home_dir()` 在 OHOS 上解析到系统用户目录 `/storage/Users/currentUser`（应用沙箱**不可写**）。
下游按桌面惯例在 `setup` 里用 `home_dir()` 拼 `~/.<app>` 建目录 → EPERM → `setup` 返回 `Err` →
tauri panic → panic 跨 ArkWeb/ArkTS 的 FFI 边界展开 → SIGABRT
（200 多行：`appspawn exit with signal:6`、`DFX_SignalHandler signo(6)`）。

旁证：openharmony-ability 已把沙箱路径传进来了——`native_ability/src/main/ets/ability/NativeAbility.ets:58`
的 `basePath: context?.filesDir`，Rust 侧 `crates/ability/src/app.rs:90` 读取 `basePath`。

**复现**：最小 tauri-ohos 应用 `setup` 里
`app.path().home_dir()?.join(".x")` 建目录（或直接 `dirs::home_dir()`）→ 真机 EPERM。

**建议**（已写进 tauri #1）：`PathResolver` 加 `#[cfg(target_env = "ohos")]` 分支，`home_dir()`
返回沙箱 filesDir（来自 `basePath`，如 `/data/storage/el2/base/files`），
`config_dir`/`data_dir`/`cache_dir`/`app_config_dir` 等同理收敛到沙箱内。
判据：`setup` 写 `~/.x` 不再 EPERM。

**本仓当前做法（样本侧绕法，非上游修复）**：cc-switch 的 `src-tauri/src/config.rs` 的
`get_home_dir()` 加 `#[cfg(target_env = "ohos")]` 返回 `/data/storage/el2/base/files`；
落档在 cc-switch 仓 `docs/OHOS-PORT.md` 第二节。

---

## 后续

- 盯两条 issue 的回应；上游修好后：
  - `@ohos-rs/ability` 发布含 `domStorageAccess` 的版本 ⇒ cc-switch 可去掉 vendored 目录、回到版本号依赖，
    同时 tauri OHOS 模板依赖要能跟上；
  - tauri 修 `home_dir()` ⇒ cc-switch 的 `get_home_dir()` OHOS 分支可删。
- 灵渠自身沉淀：踩坑清单 §4-300（启动崩溃/可写路径，对应 tauri #1）、§4-301（ArkWeb DOM storage，对应 #161）。
