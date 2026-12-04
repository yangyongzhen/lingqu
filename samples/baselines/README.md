# 人工基线（A2 · C2 发现置信度）

> **什么时候读**：要复核「迁移分析覆盖率 / 发现置信度」这两个验收数字时。
> 改扫描器后**必须**跑一遍本文 §4 的复扫命令，否则 C2 会停在旧值。

---

## 1. C2 的判定口径（代码在 `src/scanner/baseline.cj` 的 `diffConfidence`）

| 方向 | 含义 | 影不影响 C2 |
|---|---|---|
| **漏识别 missed** | 基线里有、扫描器没识别到 | **扣分**：`C2 = (基线项 − 漏识别) ÷ 基线项` |
| **误识别 extra** | 扫描器有、基线里没有 | 只计数（可能基线漏写，也可能扫描器多认） |
| **结论分歧 verdictDiff** | 两边都有、但处置结论不同 | 只计数，不影响 C1/C2 |

基线里的 `verdict` **留空**就表示"这一条只验有没有被识别到、不验结论"，不会产生 verdictDiff。

## 2. 方法（**独立枚举，不读扫描器输出**）

条目由 grep / 正则从源码枚举，五类口径与扫描器同名：

| kind | 怎么枚举 |
|---|---|
| `command` | `#[tauri::command]` 之后最近的 `fn <name>` |
| `event` | `emit(...)` / `emit_to(...)` / `listen(...)` / `listen_global(...)` 里的字符串字面量 |
| `plugin` | `Cargo.toml` 里的 `tauri-plugin-*`（去掉前缀） |
| `frontend` | 前端源码里的浏览器专有 API（`localStorage` / `confirm(` / `type="color"` / `createObjectURL` / `toDataURL` / `window.open(` / `FileReader` / `fetch(`） |
| `platform` | 源码里出现的平台 API 符号（`app_data_dir` / `app_config_dir` / `dirs::data_dir` / `std::env::temp_dir` / `std::process::Command` / `tauri_plugin_opener` / `clipboard-rs` / `rfd::` …） |

**边界（如实）**：这是"独立实现 + 人工抽查"的基线，**不是逐行通读源码写出来的**。
它的价值在于「另一套枚举路径」——能抓出扫描器的**漏识别**；但两边都漏的条目它抓不到。
`verdict` 全部留空，所以本文**不主张**任何 C1/结论层面的准确度。

## 3. 五份基线与实测读数（2026-12-04）

| 样本 | 基线条目 | C2 | 漏识别 | 误识别 |
|---|---|---|---|---|
| habit-tree | 24 | **95.8%** | 1（`platform/dirs::data_dir`） | 0 |
| EcoPaste | 107 | **98.1%** | 2（`event/clipboard://updated`、`platform/dirs::data_dir`） | 2 |
| dbx | 857 | **99.3%** | 6（5 条 `event/mcp-*`、`plugin-*` 进度事件 + `platform/app_local_data_dir`） | 9 |
| HuLa | 148 | **97.3%** | 4（`event/notify_enter`、`notify_leave`、`ws-connection-lost`、`platform/dirs::data_dir`） | 22 |
| m3u8dl-tauri | 12 | **83.3%** | 2（`platform/dirs::data_dir`、`platform/rfd::`） | 2 |

> **五份全部 ≥80%**，达到 A2 的发现置信度门槛（口径见 `docs/需求追踪.md` A2）。
> 但**漏识别是真实缺口，不是噪声**：`dirs::data_dir` 在 4 个样本上都被漏（扫描器的平台符号表里没有它，
> 而它正是"鸿蒙上 `dirs::data_dir()` 返回 None 导致启动崩溃"的根因符号）；`rfd::` 同族。
> 这些已记在 `docs/评测报告.md` §A2 的"待补"里，**没有**靠改基线把它们抹平。

### rust-music 为什么没有基线

`scan` 对它返回 **0 个条目**（`counts=0`）——扁平布局工程（`src-tauri` 就是工程根）五类清单全部为空。
这是已知缺陷（`AGENTS.md` §4-106 同族），**不是**它没有迁移单元。
在修好扁平布局扫描之前，给它做基线只会得到 `C2 = 0%` 的假象，所以**不做**，并在此如实登记。

## 4. 复扫命令（改扫描器 / 改基线后必跑）

```bash
lingqu-cli scan --path <工程>            # 会自动找 samples/baselines/<工程名>.json
# 读数在 .lingqu/scan/<工程>.json 的 C1 / C2 / confMissed / confExtra
# 明细在 notes 里的「漏识别 / 误识别 / 结论分歧」三行
```

`scan` 的基线解析顺序（`src/main.cj`）：命令行 `--baseline` 显式给 → 否则找
`samples/baselines/<工程名>.json`；都没有就 `C2 = null` 并写明"未提供人工基线"（**不编 100**）。
