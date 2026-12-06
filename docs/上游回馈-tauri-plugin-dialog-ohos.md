# 上游回馈：`tauri-plugin-dialog` 的 OpenHarmony 支持（待提交 PR）

> 状态：**补丁已实现并在真实工程上验证到「GTK 消失 + debug/release 双 profile 编过 + ArkTS 分发器通过 hvigor」**；
> **真机功能验证（picker 弹出、路径回填）尚未完成**——早期记的"picker 已弹出"经复查作废
> （那一版应用其实启动即崩，版面里的文件列表是残留窗口；`OnPageEnd` 全量计数为 0）。
> 现在的卡点不在签名：签名已通、应用能启动，但**前端页面在鸿蒙上没加载**（`OnPageEnd` 从未出现），
> 因此 dialog 走不到。
> 目标仓库：`tauri-apps/plugins-workspace` → `plugins/dialog/`；本地实验版本 **2.9.0**（HuLa 用的是 2.7.1，同结构）。

## 现象

Tauri v2 应用只要依赖 `tauri-plugin-dialog`，交叉编译到 `aarch64-unknown-linux-ohos` 必失败，报一长串 GTK 族错误：

```
error: failed to run custom build command for `glib-sys v0.18.1`
error: failed to run custom build command for `atk-sys`, `gdk-sys`, `gdk-pixbuf-sys`,
       `pango-sys`, `cairo-sys-rs`, `gio-sys`, `gobject-sys`
  pkg-config has not been configured to support cross-compilation
```

按常见建议去 patch `tauri` / `wry` / `tao` **没有用**——这条链跟它们无关。

## 根因（三处，缺一不可）

1. **`rfd` 被目标段拉进鸿蒙依赖图**。插件在
   `[target.'cfg(any(macos, windows, linux, dragonfly, freebsd, openbsd, netbsd))'.dependencies]`
   里声明 `rfd`，而 **OpenHarmony 的 `target_os` 就是 `linux`** ⇒ 命中。源码里 `rfd` 只在
   `#[cfg(desktop)]` 使用（鸿蒙走 `#[cfg(mobile)]`），但 **cargo 不看 rustc cfg，依赖照样构建**。
   真链：`glib-sys ← atk-sys ← gtk-sys ← rfd ← tauri-plugin-dialog`。
2. **`rfd` 在鸿蒙上无法「关掉后端」**。`rfd-0.16/build.rs` 强制二选一：
   `You need to choose at least one backend: gtk3 or xdg-portal`。`gtk3` = 上面那条 GTK 链，
   `xdg-portal` = `ashpd → zbus → D-Bus`（鸿蒙没有 D-Bus）。所以只能把 `rfd` 整个摘出依赖图。
3. **`mobile.rs` 在鸿蒙上编不过**：`init()` 里的 `handle` 只由
   `register_android_plugin` / `register_ios_plugin` 产生，鸿蒙两个 cfg 都不命中 ⇒
   `cannot find value handle`。也就是说：**即使摘掉 `rfd`，插件本身仍不能为鸿蒙编译**。

## 建议改动（已在 fork 上实现）

| 文件 | 改动 |
|---|---|
| `Cargo.toml` | `rfd` 与 `raw-window-handle` 的目标段加 `all(not(target_env = "ohos"), any(…))` |
| `src/lib.rs` | `#[cfg(desktop)]` → `#[cfg(all(desktop, not(target_env = "ohos")))]`；`#[cfg(mobile)]` → `#[cfg(any(mobile, target_env = "ohos"))]`（插件的 build script 把鸿蒙判成 `desktop`，不改判的话桌面实现连同 `rfd` 仍会被编进来）；新增 `#[cfg(target_env = "ohos")] pub mod ohos;` |
| `src/mobile.rs` | `Dialog` 改为持有 `Option<PluginHandle<R>>` + `AppHandle<R>`；`init()` 在鸿蒙返回 `Ok`（无句柄）；四个操作在无句柄时转交应用注册的 handler |
| `src/ohos.rs`（新增） | `set_file_handler` / `set_message_handler`：应用侧的实现（如 ArkTS `DocumentViewPicker`）注册进来，插件保持与 ArkTS/napi 解耦 |

设计取舍：**插件只负责「能编、能注册、把请求交给应用」**，具体 picker/对话框由应用实现——
因为 ArkTS 侧代码本来就是每个应用自己的（`EntryAbility.ets`），插件不可能内置。

## 验证（真实工程，Tauri v2 + OpenHarmony）

以 HuLa（`com.hula.pc`，`.so` 名 `libhula_app_lib.so`）为样本：

| 判据 | 结果 |
|---|---|
| `cargo tree --target aarch64-unknown-linux-ohos -i glib-sys` | `nothing to print`（GTK 整族退出依赖图） |
| `cargo build --target aarch64-unknown-linux-ohos --lib`（debug / release） | 均 **0 error**；release 产物 43,166,096 B |
| 产物符号 | `.so` 里 `gtk_init` / `gdk_pixbuf` 命中 **0** |
| `lingqu-cli hap`（hvigor 审 ArkTS） | `built=true`、HAP 44,620,804 B、无 `10605038 ArkTS Compiler Error` |

应用侧接入（同仓库 lingqu 的实现，供参考）：

```rust
// 应用启动时（target_env = "ohos"）
tauri_plugin_dialog::ohos::set_file_handler(Arc::new(move |save, multiple, payload| {
    // 投递主线程 → 调 ArkTS (globalThis as ESObject).__ohos_dispatch(...)
    // ArkTS 用 DocumentViewPicker 选文件，写 .tmp 再 rename，Rust 轮询读结果
    bridge::dispatch_file(save, multiple, &payload)
}));
```

## 未验（会说清，不充数）

- **真机功能验证未完成**：签名需要一次 AGC 授权（人工），做完才能装机点按钮验 picker 弹出与路径回填；
- 版本差异：验证在 `2.7.x` 结构上做，fork 上的补丁按 `2.9.0` 同步；2.9.0 的 `cargo check` 需
  monorepo 全量依赖，未单独跑。

## 与「应用侧同名 shim」方案的取舍

| 方案 | 前端改动 | 每工程工作量 | 备注 |
|---|---|---|---|
| 应用侧同名 shim（现状兜底） | 0 | 每工程 ~50 行 Rust + ArkTS | 不依赖上游；无法惠及别人 |
| **本补丁（推荐）** | 0 | 只需注册 handler + ArkTS 实现 | 一次上游改动，所有工程受益 |
