# 平台 API 降级落地（`platform-api` 判 fail 时逐条照做）

> 语料：cc-switch 收口（0.39.236，8 类 API 手补，`verify` platform-api pass）+ note-gen 重跑
> （2026-12-24，5 处缺降级：`app_cache_dir` / `app_config_dir` / `HOME` / `std::process::Command` /
> `app_log_dir`）。`verify` 的 `platform-api` 项会**点名到具体 API 与落点行号**（note 里带修法）。
>
> **判空口径**：`Ok(None)` / `Some(None)` / `return None` / `todo!()` / `unimplemented!()` /
> **返回桌面风格路径** 都算「鸿蒙分支是空壳」= 没落地（`verify` 判 fail）。

## 通用写法（先落沙箱根）

鸿蒙沙箱可写根固定是 **`/data/storage/el2/base/files`**（`app_data_dir` / `app_local_data_dir` /
`app_config_dir` / `app_cache_dir` / `app_log_dir` 在鸿蒙上**不报错但返回桌面路径**
`/storage/Users/…`，后续 `create_dir_all` 必 EPERM ⇒ **别信返回值**）：

```rust
#[cfg(target_env = "ohos")]
pub fn ohos_files_root() -> std::path::PathBuf {
    std::path::PathBuf::from("/data/storage/el2/base/files")
}

/// 配置 / 缓存 / 日志 / 临时目录统一从它派生（建目录前先 create_dir_all）
#[cfg(target_env = "ohos")]
pub fn app_config_dir() -> std::path::PathBuf { ohos_files_root().join("config") }
#[cfg(target_env = "ohos")]
pub fn app_cache_dir()  -> std::path::PathBuf { ohos_files_root().join("cache") }
#[cfg(target_env = "ohos")]
pub fn app_log_dir()    -> std::path::PathBuf { ohos_files_root().join("logs") }
#[cfg(target_env = "ohos")]
pub fn temp_dir()       -> std::path::PathBuf { ohos_files_root().join("tmp") }
```

## 8 类 API 逐条改法

| 命中项 | 鸿蒙侧落法 | 常见坑 |
|---|---|---|
| `app_data_dir` / `app_local_data_dir` / `app_config_dir` / `app_cache_dir` / `app_log_dir` | `#[cfg(target_env = "ohos")]` 分支返回上表沙箱子目录（配置 `config/`、缓存 `cache/`、日志 `logs/`） | 返回值不报错却是桌面路径 → EPERM；日志落点要与 log 插件 `TargetKind::Folder` 一致 |
| `HOME` / `APPDATA` / `dirs::data_dir()` / `dirs::config_dir()` | 给 `home_dir()` 加 ohos 分支返回 `ohos_files_root()`；`dirs::*` 调用点同样改走沙箱 | 桌面 `~/.app` 在鸿蒙不可写（§4-301 同族：setup hook Err ⇒ panic ⇒ SIGABRT） |
| `std::env::temp_dir()` | 固定 `files/tmp`（先 `create_dir_all`） | cc-switch 是 4 处 `temp_dir()` 统一收到 `config::temp_dir()` 一个点 |
| `std::process::Command` | **能不用就不用**：多数调用可换纯 Rust（如读 `/proc/sys/kernel/osrelease`、`/proc/sys/kernel/hostname`）；确需外部命令 ⇒ **绝对路径 + 超时 + 失败回投** | PATH 里没有 coreutils 时 `exit 127`（§4-71） |
| `tauri_plugin_opener`（`open_url` / `open_path` / `reveal_path`） | 走 Want 桥：`ohos_bridge.rs` 的 `open_url`/`open_path` + ArkTS 分发器 `startAbility`（`ohos.want.action.viewData`）；**打开沙箱目录三方应用做不到** ⇒ 如实提示路径并登记 `limit` | 鸿蒙侧别装配 `tauri-plugin-opener` |
| `tauri-plugin-clipboard-manager` / `clipboard-rs` | `@ohos.pasteboard`：`getChangeCount()` 知道"变了"，但 `getDataSync()` 未授权时**返回空而不报错**，声明 `READ_PASTEBOARD` 会**装不上**（`9568289`）⇒ 自动采集类**登记 `limit`** | 别写"已适配"（§4-190） |
| `tauri-plugin-dialog` / `rfd::FileDialog` | 原生 UI 桥（见 [native-ui-bridge.md](native-ui-bridge.md)）：ArkTS `DocumentViewPicker` 拉起系统 UI，Rust 经 NAPI 请它动手 | 线程：必须 `app.run_on_main_thread(...)` 投递 |
| `notify` / tray / 全局快捷键 | 平台没有等价物 ⇒ 登记 `limit`（别静默砍功能） | 托盘优先的工程首窗见 `startup-and-first-screen.md` |

## 复验判据（改完必须跑到判定变）

1. `lingqu-cli verify --path .` 之后看 `.lingqu/verify/<工程>.json` 的 `platform-api` 项：
   要么 `pass`，要么 `limit`（**逐条写明为什么只能限制**），要么仍 `fail` 并点名到具体 API。
2. 有真机时让**实测压过静态推断**：`.lingqu/verify/<工程>.probe.json` 里 `platform:<符号>` 的
   实测结论优先于扫描结论（`probe --feature <符号>` 一类流程写 `platform:` 键；见 `device-probe.md`）。
3. **写了代码 ≠ 功能可用**（§4-191）：别只改完就报「已落地」。
4. 一条都不许「顺手删掉」：`platform-api` 是移植项（进 A4 分母），删条目等于改分母（D-020）。
