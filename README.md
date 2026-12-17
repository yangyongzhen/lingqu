<div align="center">

# 灵渠 · Lingqu

**Tauri 应用 → 鸿蒙 PC 的开箱即用一站式 AI 迁移台**

**开箱即用**——内置 AI 引擎随包分发（SHA256 校验、自动拉起），装上就能用，不用先配一套 agent 运行时；
**全程可视化**——8 屏工作台把每一步的落档、证据与卡点摊在界面上，不必去翻文件猜它走到哪了。

把「照几千字踩坑笔记手工移植一个 Tauri 应用」变成**一条命令 + 一份带证据的迁移报告**；
而且**踩过的坑会自己长成下一轮的规则、指纹与技能**。

[![Release](https://img.shields.io/badge/release-v0.39.236-00868B)](./CHANGELOG.md)
[![Tests](https://img.shields.io/badge/tests-843%20passed-2ea44f)](./scripts/test.sh)
[![Gates](https://img.shields.io/badge/gates-6%2F6%20green-2ea44f)](#-测试与质量)
[![Language](https://img.shields.io/badge/language-Cangjie%20%2F%20Rust%20%2F%20ArkTS-00868B)](https://cangjie-lang.cn)
[![Platform](https://img.shields.io/badge/platform-Windows%20→%20HarmonyOS%20PC-lightgrey)](#-平台与验证范围)
[![License](https://img.shields.io/badge/license-MIT-2ea44f)](./LICENSE)
[![Live Demo](https://img.shields.io/badge/live%20demo-%E5%9C%A8%E7%BA%BF%E9%A2%84%E8%A7%88-6c8cff)](https://yangyongzhen.github.io/lingqu/)

[**🖥 在线预览界面（GitHub Pages）**](https://yangyongzhen.github.io/lingqu/) · [30 秒了解](#-30-秒了解) · [为什么是它](#-为什么是它) · [AI 自动进化飞轮](#-ai-自动进化飞轮本项目的特色) · [截图](#-截图) · [能做什么](#-能力矩阵) · [快速开始](#-快速开始) · [测试与质量](#-测试与质量) · [架构](#-架构) · [命令表](#-命令表) · [文档](#-文档地图) · [路线](#-路线与质量目标) · [**📖 项目介绍**](docs/灵渠%28lingqu%29项目介绍.md)

> 💡 **上面的网页仅为界面演示，不是本项目的形态**：灵渠是**桌面应用**（仓颉 + cj-tauri 外壳）——
> **内嵌智能体、开箱即用**，交付物为**单个可执行文件**（AI 引擎随包，**双击即可运行**，无需安装任何依赖），
> 唯一需要配置的只有**模型 API Key**。

</div>

> **English TL;DR** — Lingqu is a desktop workbench (Cangjie + `cj-tauri` shell, built-in
> [`cjh`](https://atomgit.com/qq8864/cjh) coding-agent engine) that migrates real Tauri apps to
> **HarmonyOS PC**: scan → dependency matrix → rule-based code rewrite → cross-compile → HAP assembly →
> automatic signing (AGC) → `hdc` deploy → on-device verification → risk-graded report.
> **The agent is the worker, the tools are its hands, humans only step in when it asks** (ADR D-015).
> Its distinguishing feature is a **self-evolution flywheel**: the agent writes its own lessons to
> `<project>/.lingqu/notes/`, unknown errors accumulate as normalized signatures in
> `.lingqu/diagnose/misses.jsonl`, and only after human review do they become fingerprints / rules / skills
> that the next run consumes. 843 unit tests, six local gates, MIT.

---

## 📋 项目信息

| 项 | 内容 |
|---|---|
| **项目进度** | **100%（A1–A5 全部达成）** |
| **技术基础** | 本项目**站在两个已开源项目之上**，不复刻基础件、聚焦迁移工具链本身：外壳/UI 框架 [**cj-tauri**](https://atomgit.com/qq8864/cj-tauri)（仓颉 + 系统 WebView 的跨端应用框架）与内置 AI 引擎 [**cjh**](https://atomgit.com/qq8864/cjh)（仓颉 Coding Agent Harness，进程外 REST+WS）——两者同为本人开源（MIT），已分别在桌面与鸿蒙真机验证 |
| **最后更新** | 2026-12-17 |

**进度描述**：**0.39.236（验收口径保持 100%）**：cc-switch 收口——8 类平台 API 全部补鸿蒙降级、前端事件监听加可观测日志，真机 `verify` **7/7 pass（100%）**（`platform-api` pass、`events` pass，2 条真机日志行证据：`session-index-status`、`usage-cache-updated`），`report` 重生成、verify 通过自动 `export` ok=true；本仓修掉 `platform-api` 判定假绿/误报（cfg 三值求值、内层 cfg 块 / 函数签名 / 跨文件 `mod` 门控、路径 API marker 收紧 + `platformApiUsedInBody` 同源）与 probe 两处失真（`--event` 只认期望日志行、hilog 窗口 200→2000），单测 **843**、版本 **0.39.236**（样本仓提交 `0eecbb41`，本仓 `634627b`/`4b00e0c`）。

**上一轮（0.39.208，进度 95% → 100%）**：本轮把验收账收口。① **A1 五个样本完整链**——本机五样本 `hap/deploy/verify/report` 四份落档全齐：EcoPaste 85% · dbx 83% · rust-music 100% · m3u8dl-tauri 80% · **note-gen 100%**（均值 89.6%）；并修掉一处会让报告与落档不一致的隐患：五份 `report` 全部比 `verify` 旧（最早停在 11-03），已按当日最新落档重生成（§4-133 过期快照）。② **note-gen 补齐尾款**（`pnpm build` → `cargo tauri ohos init` → `port --apply` → 交叉编译 → `sign --auto --newKeys` → `hap` → `deploy` → `verify`）：`.so` **31,834,408 B**、前端指纹 **679/679**、signed HAP **33,611,070 B**、真机 `installed/started/pageLoaded` 全 true、`verify` **100%（3/3）**。③ **沿途修掉四个「判据只说存在、不问内容」的工具缺陷**：`R2-PORT-002` 只改一处 tauri 版本（target 段仍写 =2.11.6 ⇒ cargo 选版失败）、`R2-PORT-006` 见 `[patch` 就跳过（实际只换了 clipboard、tauri 仍是 crates.io 版 ⇒ GTK 链进图）、`R2-PORT-025` 移出 dialog 插件却没同步门控 `capabilities`、`R2-PORT-020` 不认 `cfg(target_os="linux")` 段头（keyring→zbus→nix 就是这条路进来的）；另手工门控 12 处桌面 crate（`font_kit`/`portable_pty`/`keyring`/`machine_uid`/`trash`）——**这条已记成下一轮规则化待办**。④ **A4/A2/A3 复核**：能力位 **16 app / 4 limit = 80%**、C1 100% / C2 83.3~99.3%、人工介入 **1.6 处/应用**。**R-1（飞轮零人工干预闭环）与 R-2（Recall ≥80%）是作者自设的内部加严指标，状态如实保留在 [`docs/需求追踪.md`](docs/需求追踪.md) §五**（R-2 仍 50%、缺 ≥3 个新盲测样本）。

**更早（0.39.201，进度 90% → 95%）**：本轮清掉了 `docs/需求追踪.md` 里标着「当前最大的口径缺口」的 **R-3**，并把「自动改造后真的能编过」补成了端到端实证。① **A4 能力位矩阵落库 + 全部实测**——把系统能力位做成唯一真相点 `src/capability.cj` 的 `capabilityCatalog()`（`t2h:capability` / `lingqu-cli capability` 出 `.lingqu/capability/<工程>.json`，`verify` 也带上同一口径），20 项逐项在真机验到：`app` **16** / `limit` **4** / `unknown` **0** ⇒ **可用率 80%**（0.39.195 时只有 54%）；其中保存对话框（补 `fileSuffixChoices`）、通知（`requestEnableNotification` + 活动通知数 active=1）、keychain（`@kit.AssetStoreKit`）、分享（Share Kit）、deep link（`module.json5` 的 uris）、音频播放/录音（ArkTS `AudioKit`）、相机（`CameraKit`）、全局快捷键（`hotkeyChange` + KeyCode 枚举）都是从 `unknown`/`limit` 转成 `app` 的；剩下 4 项 `limit` 是已坐实的平台限制（打开外部目录、托盘、截屏录屏、剪贴板自动采集）。② **5 样本按 D-020 复核**（只数移植验收项）：dbx **83%**、EcoPaste **85%**、rust-music **100%**，均值 **89%**；m3u8dl-tauri / note-gen **无 verify 落档 ⇒ 未跑、不进平均**（不是 0 分）；同轮 `batch` 读数：人工介入 **1.6 处/应用**（≤5 ✅）。③ **干净工程端到端**（`git archive HEAD` 导出、无任何手工修复）只跑一条 `port --apply` ⇒ 交叉编译 **exit=0 / 0 error**、产物 `libhula_app_lib.so` **18,284,944 B**——过程中抓到四个真缺陷（024 挑错文件、008 写出冲突的 cargo 源导致连 `Cargo.toml` 都读不进、同文件多规则写回互相覆盖、dialog 移出鸿蒙依赖从没规则化），并补齐规则 **025/026**（规则 24 → 26）。④ **探针/回投链路三层修复**（同步分支结果被预删 ⇒ 120s 超时、日志只在结尾写 ⇒ 永远是上一轮、`401` 其实是参数错）。**当时的剩余 5%**（已在 0.39.208 收口为 100%，见上段）：① **规则库多样本压力测试**（R-2，有效分母仍只有 1，Recall ≥80% 未达标）；② **飞轮无人干预闭环**（R-1，只有初证）；③ m3u8dl-tauri / note-gen 补齐 verify 落档（现在是「未跑」而不是「不过」）；④ 4 项 `limit` 若要继续抬分需做 ArkTS 桥。更早的 85% → 90%、70% → 85% 段落已压缩进 [`docs/进度记录.md`](docs/进度记录.md) 与 [`CHANGELOG.md`](CHANGELOG.md)。

---

## 🎯 30 秒了解

| | |
|---|---|
| **是什么** | 一个**桌面工作台**（仓颉外壳 + 8 屏导航 + 右栏 AI 面板），把「把一个真实 Tauri 应用迁到鸿蒙 PC」做成**看得见、可断点、有证据**的流水线 |
| **谁在做迁移** | **内置的 AI agent `cjh`**（进程外 `127.0.0.1:8765`，REST + WS）。我们不替它决定每一步怎么做，只给它**器官**（`t2h:*` 命令、`lingqu-cli`、落档、技能、轮次预算）和**刹车**（预算 / 停滞 / 一键停止） |
| **凭什么叫完成** | **落档说了算**：`.lingqu/<步骤>/<工程>.json` 里的判定字段通过才算通过；退出码 0 不算、AI 说"好了"也不算 |
| **为什么是仓颉** | 外壳（`cj-tauri`）、迁移引擎、AI 引擎（`cjh`）同栈；一个业务包 `src/` 编出桌面与鸿蒙两端产物，没有 Node/Python 运行时依赖 |
| **特色** | **AI 自动进化飞轮**：经验与未命中错误由 agent 自己落盘，攒够次数后由人裁决进指纹 / 规则 / 技能库，下一轮自动吃上（见 [专章](#-ai-自动进化飞轮本项目的特色)，设计细节见 [`docs/AI自进化飞轮.md`](docs/AI自进化飞轮.md)） |
| **特色** | **HAP 包自签名机制（纯仓颉实现，全程摆脱 DevEco Studio）**：本地签名链（纯仓颉 AES-128-GCM 解密口令 + 调用 hap-sign-tool）与 AGC 云生成双路线，`sign --auto` 一条命令 → `signed=true` + 真机装机启动——**迁移的最后一公里不依赖任何重型 IDE，一键到真机跑起来** |
| **现状** | **v0.39.236**：46 个 `t2h:*` 命令 · 25 条 CLI 子命令 · **843 例单测** · **33 条改造规则** · 30 条错误指纹 · 8 步流水线六道门禁全绿（**按版本的改动见下方「版本现状」，逐版一行**） |

---

## 版本现状（新在上，逐版一行）

- **v0.39.236**：两件（**cc-switch `platform-api` 收口 + events 真机取证**——8 类平台 API 补鸿蒙降级、前端事件监听加观测日志，
  真机 `verify` 7/7（100%）与 `events` 2 条日志行证据；**判定层修假绿/误报**——cfg 三值求值、内层 cfg 块 / 函数签名 / 跨文件 mod 门控、
  路径 API marker 收紧 + `platformApiUsedInBody`；probe `--event` 只认日志行 + hilog 窗口 2000 行。单测 843）
- **v0.39.235**：一件（**「前端起来了但界面报错」进任务书**——ArkWeb 默认不开 DOM storage ⇒ `window.localStorage` 是 `null`、前端 `getItem` 抛 TypeError 停在应用错误边界而 `pageLoaded=true`；任务书新增 `## 前端起来了但界面报错（ArkWeb 开关缺位）`（26→27）+ 技能 §2.6 + 踩坑 301。后续补记（2026-12-16）：补丁已 vendored 可复现、上游 issue `openharmony-ability#161` / `tauri#1` 已提、`targets/ohos` 重验通过。单测 836）
- **v0.39.234**：一件（**「可写路径」进任务书**——鸿蒙上 `dirs::home_dir()` 返 `/storage/Users/currentUser` 不可写 ⇒ `setup` 返 Err ⇒ panic 跨 FFI 边界展开 ⇒ SIGABRT；任务书新增 `## 可写路径`（25→26）+ 技能 §2.5 + 踩坑 300）
- **v0.39.233**：一件（随包 **cjh 1.6.27 → 1.6.29**：工具 schema loadout / 执行纪律 / bash 管道错误修复）
- **v0.39.232**：一件（**`R2-PORT-032` 整模块缺失改聚合输出**——整模块未实现 ⇒ 一条「换模块」建议，不再逐条报；任务书 `①c/①d` + 技能配方 + 踩坑 298/299）
- **v0.39.231**：一件（随包 **cjh 1.6.26 → 1.6.27**：后台任务生命周期兜底 #20 `hasUnfinishedBgTask` / #21 先 `harvestAll` 再 `killAll`）
- **v0.39.230**：一件（随包 **cjh 1.6.25 → 1.6.26**：上游修复社区 issue #17 InterruptGate 不清 / #18 settings 未知键静默 OK / #19 断线误标 corrupted）
- **v0.39.229**：一件（**托盘/菜单「整模块缺失」沉淀到三层**——`R2-PORT-032` 分类处置（整块门控 + 鸿蒙同签名 no-op + 登记平台限制）+ 技能 no-op 写法 + 任务书 `①b`）
- **v0.39.228**：一件（**任务书补三节行为纪律 + 两条桌面 API 门控规则 `R2-PORT-032`/`R2-PORT-033`**——回退纪律 / cfg 门控要连调用点 / 编译节奏；同日修正 `hasWordOf` 含中文注释按字节切片会抛 utf8 异常。单测 833）
- **v0.39.227**：一件（**`R2-PORT-031` 源码侧 Linux 专属门控体检**——鸿蒙的 `target_os` 也是 `linux`，`#[cfg(target_os = "linux")]` / `cfg(unix)` / 无门控的 `mod X;` 会把 gtk / webkit2gtk / `tauri::tray` 一族拉进鸿蒙产物（cc-switch 实测 77 个错误里 23 个 `gtk`、18 个 wayland_blur、12 个 linux_window_geometry）；**只报不写**、点名到 `文件:行`；与 020 分工：020 管 `Cargo.toml` 依赖段、031 管源码里的 `mod`/`cfg`。单测 829）
- **v0.39.226**：一件（**启动守卫**——内置 agent 把打包版 GUI 当 CLI 调用（`main.exe resume --path .`）时多开一个窗口还挂死回合：GUI 收到任何参数即打印「请用 lingqu-cli.exe」并 `exit(2)`、不建窗口；同机第二个实例只提示「已在运行（PID n）」后退出（`LINGQU_ALLOW_MULTI=1` 可并行）；判据全为纯函数。单测 825）
- **v0.39.225**：一件（**`verify` 的 `frontend` 项不再拿"截图存在"当"界面可见"**——白页那张截图近白 100% 仍判 `pass`；`windowUrlGap` 非空 ⇒ `unknown`，证据文案改为「真机截图 N 张（截图存在 ≠ 界面可见）」。单测 821）
- **v0.39.224**：四条判据口径（`deploy` 挂「渲染未证实」+ 落档 `renderUnproven`、`verify` 的 `launch` 记 `unknown`、`AssetDiff.ok()` 要求 `distCount>0`、界面预算改 `(CJ.maxIterations || 40)`）；真机复验：纯白页 100% 且两条判据同时成立。单测 820）
- **v0.39.223**：一件（**界面上显示版本号**——用户实测「界面上没有显示版本号」，而左栏底部其实写着写死的假值「骨架 0.2.0」：§4-94 的老问题。应用版本唯一来源 `LINGQU_APP_VERSION` → `t2h:env.version`，顶栏 `#appVer` 显示 `v0.39.223`、左栏显示 `v… · cj-tauri 2.3.5`（框架版本取自 `system:version`，拿不到显示「—」）；单测钉住常量与 `cjpm.toml` 一致 ⇒ 版本**四处一致**；`ui_report.appVersion` 可断言。单测 815）
- **v0.39.222**：两件（**白页判据补完**——干净 HuLa 的"八步全绿却纯白"真因是窗口在、但没有 `url`：页面被加载了却不进任何路由，业务 JS 一行不跑；新增 **`R2-PORT-030`**（只报不写，按 JSON 解析判 `app.windows` 数组里缺 `url` 的窗口并点名 label），`deploy` 落档与返回体增 `windowUrlGap`，页面已加载且缺口非空时在 `nextStep` 指路"若纯白照成功移植仓补 url 后 build 重编"——**不判失败**，因为 m3u8dl / note-gen 不设 url 也正常；坑清单续号 §4-293/294/295 入库（配置编译期嵌入 / git 依赖只按 rev 记指纹 / 白页=窗口无 url），条数 279 → **282**、编号 → 1…295。单测 812）
- **v0.39.221**：一件（**`deploy` 不再把"起得来"当"界面出来了"**——`pageLoaded=false`（已判定没捕到 `OnPageEnd`）时 `verdict.ok` 必须降级为不通过；三态口径：`pageLoadedKnown=false` 仍不说话，不许把"没测到"写成"没通过"。这次"八步全绿却黑屏"就是旧判据放过去的）
- **v0.39.220**：一件（**飞轮从"建议"改成"闸"**——`flywheelClosureGateOf`：失败 ≥1 步且 `.lingqu/notes/` 为空 ⇒ 收口结论强制挂"未收口"，不许报"已完成"）
- **v0.39.219**：一件（**干净 HuLa 真机启动即闪退的真因**——`R2-PORT-024` 从来没有写回分支：决策写 `applied`、`configuration.rs` 一字未动 ⇒ 鸿蒙仍走 `resource_dir()` ⇒ panic ⇒ `panic=abort` 变 SIGABRT；补写回 + 结构性回归测试：022/023/024 必须有 `o.id ==` 分支）
- **v0.39.218**：三件（**干净 HuLa 源在界面里跑完 8/8**；**飞轮测成硬读数**——228 行 trace 里 `notes`/`diagnose`/`pr` 调用 0 次；开发树 `lingqu-cli` 补运行时 DLL 并入门禁第 ⑤ 闸）
- **v0.39.217**：一件（**开发契约体积治理**——`AGENTS.md` 里 263 KB 的踩坑清单每轮会话都被整份注入提示词（占全文 94.4%），现迁到 `docs/踩坑清单.md` **按需查**：`AGENTS.md` **278,663 → 21,861 字节（−92%）**，§4 改为「三条检索式 + 必查 12 条 + 新坑往哪放」索引，尾部被埋的沉淀层级与文档同步清单提升为正式 §5；**踩坑编号一个不改**（全仓 800+ 处 `§4-xxx` 引用继续有效），重复号的后几条改号 285–289 并在行首标〔原编号 N〕，166/220 两条断头正文原样保留并标注；同批同步 15 处「清单位置 / 条数」声明（274 → **276 条**）。验证：276 条逐条比对**0 条缺失/改动**，八节标题齐全、残留踩坑表格行 **0**。单测仍 806）
- **v0.39.216**：两修一增（**真机补测把两处「判据自己造数据」挖出来**——① 事件清单的假项：`parseEvents` 用裸子串匹配，`once(` 命中 `src/cover.rs` 的 `raw.rsplit_once("url=")`，于是"事件"名叫 `url=`，那项 `events` 永远只能 unknown；现改词边界 `markerIndexIn` + `once(` 只认 `.once(` + 事件名形态闸 `eventNameOkOf`，rust-music-3 重扫 `events: []`、`verify` 不再出现该项；② `platform-api` 全落地被写成 `limit`、报告据此报「受平台限制」中风险，现判 `pass`，rust-music-3 `verify` 5/5=100%、风险中→低；③ 新增 `LINGQU_UI_PROBE=signlogin` 自检与 `ui_report.signLoginProbe/signLoginProbeFail`，真机实测命令行 `sign --login` 写的 `~/.lingqu/sign/login-url.json` 能在 ⑤ 屏上屏：`signLoginSource=file`、`signLoginProbe=1`）
- **v0.39.215**：三件（**判据与通道脱节收口**——① `probe --event`：`verify` 的「后端事件回投」只认 `probe.json` 的 `event:<名称>`，而 `probe` 以前只写功能名 ⇒ 那条判据**没有生产者**、永远 unknown；现在 `probe --path . --event <事件名> --click-file <按钮文本文件> --expect-log-file <期望日志行文件>` 点一次、日志出现那一行才判 pass，事件模式**必须**带日志证据（只按了按钮证明不了事件回来了），键名与校验收成纯函数 `probeEntryKeyOf`/`probeEventArgsErrorOf`；② **登录链接落档** `~/.lingqu/sign/login-url.json`：`sign --login` 常由 agent 在后台跑，链接只打在它 stdout 里、**人看不到**，现在 `agcLogin` 一算出 URL 就写盘、应用 ⑤ 屏读同一份文件显示「命令行正在等你登录」+ 可点按钮，`loginUrlFileVerdictOf` 15 分钟 TTL 防死链，`ui_report` 增 `signLoginSource`；③ **README 对外数字停在三周前**：徽章 `v0.39.130`/`649 passed`、门禁说明 `470 例 / 50 个测试文件`、质量表 `719 例`、架构图 `43 条命令`/`753 例`、踩坑清单 `119 条`、最后更新 `2026-12-07` 全部按实测更正，历史版本段落的当轮读数原样保留）
- **v0.39.214**：一件（**修「总卡在签名」的死循环**——`sign --auto` 起完登录**只等 2 秒**就返回，CLI 进程退出 ⇒ 回调端口关闭 ⇒ 用户授权后的回调打空 ⇒ token 永远存不下来 ⇒ 每次都停在签名；现在 `startLoginForAuto` **等到底**（默认 180s，`LINGQU_SIGN_LOGIN_WAIT` 覆盖）并返回 Bool，新增 `autoSignWithLogin` 在**同一进程**里重读令牌接着签；`SignLoginState.browserErr` 让"已自动打开浏览器"这句话变成真的；`loginWaitVerdictOf` 三档区分 ok/failed/timeout。实测：等待期间 `127.0.0.1:28078 LISTENING`，登录完成后流程推进到 ⑤证书/⑥profile 下载。单测 800）
- **v0.39.213**：两件（**会话接续要说清「这是哪一代」**——`TaskBoard` 增 `sessionAt`/`sessionProject`，纯函数 `sessionResumeNoteOf` 给出"已接续 X 的会话（上次 21:30）"/"会话属于上一个工程 X"，前端统一走 `showSessionNote`，`ui_report` 增三字段；**`hap` 失败原因指路**——`firstError` 改为「带错误码优先」，`hapSignHint` 补 `11014003`（口令解不开 .p12 ⇒ `sign --auto --newKeys`），新增指纹 FP-032。单测 798）
- **v0.39.212**：三条（**搬权限不许把窗口作用域搬窄**——`capabilityDialogGateOf` 原来按目录顺序取第一份"桌面专属" capability，note-gen 里拿到的是 `desktop-screenshot-*` 那份，于是 `default.json`（作用域 `main/screenshot/pdf-print-*/editor-*`）的 `dialog:default` 搬过去后**主窗口/编辑窗在桌面上失去 dialog 权限**；现按 `capabilityScopeCoversOf` 判覆盖，覆盖不上就新建同作用域文件；**回滚路径同族缺陷** `moduleManifestTargetOf`（`.rs` 相对 `src/`、capability 相对 `src-tauri/`）；**CRLF 被整份改写** `preserveNewlinesOf`。单测 792）
- **v0.39.211**：两件（**`R2-PORT-028` TLS 族**——`reqwest_dav` 的 `default = ["reqwest/default"]` 拉 `native-tls → openssl-sys`，**换 rustls 后端、不摘依赖**；**复验抓到四处规则缺陷**——025 清单加 `tauri-plugin-single-instance`（`deep-link` 特性把插件拉回鸿蒙图 ⇒ `E0609 appimage`）、移出类规则的插入落点（`sectionCoversAllDesktopsOf`，否则 Windows/macOS 桌面静默丢插件）、幂等判据（`sectionExcludesOhosOf` 认自己写出的 `not(any(…ohos…))`）、`sectionActiveForOhos` 的子串误判。单测 785）
- **v0.39.210**：一件（**`R2-PORT-020` 一趟改完所有命中段头**——原实现命中第一处就 `return`，两类段头并存时 linux 段要等第二次 `port --apply`；干净样本实测单次收窄 2 处 `not(any)` + 1 处 `cfg(target_os="linux")`，`idempotent=true`。单测 784）
- **v0.39.209**：三件（**三条规则化欠账**——`R2-PORT-020` 认 `cfg(target_os="linux")`/`cfg(unix)` 段头并整体包 `all(…, not(ohos))`；`R2-PORT-026` 把桌面 crate 的 `not(any(android,ios))` 与 `any(android,ios)` **成对**加宽到 ohos（只有桌面分支时不改、报需人工）；`R2-PORT-025` 移出 dialog 时**同步门控 capabilities** 里它的权限。单测 780）
- **v0.39.208**：三件（**验收口径 100%**——① A1 五样本 `hap/deploy/verify/report` 四份落档全齐（EcoPaste 85 · dbx 83 · rust-music 100 · m3u8dl 80 · note-gen 100，均值 89.6%），并把五份过期 `report` 按最新 `verify` 重生成；② note-gen 尾款补齐到 `verify 100%`（`.so` 31,834,408 B、指纹 679/679、signed HAP 33,611,070 B、真机装启 + 页面加载）；③ `docs/需求追踪.md`/`docs/实施路线图.md`/README 三处进度统一为 100%，R-1/R-2 明确标为「内部加严指标、不阻塞验收」并保留未达标事实）
- **v0.39.207**：两件（**两处「只查存在、不查内容」的规则缺陷**——① `R2-PORT-002` 只改 `[dependencies] tauri`，target 专属段仍写 `=2.11.6` ⇒ cargo `failed to select a version for tauri`，新增 `fixTauriTablesVersionOf` 把**所有** `[…dependencies.tauri]` 表的 version 统一；② `R2-PORT-006` 见 `[patch` 就跳过，而 note-gen 的 patch 只换了 clipboard、tauri 仍是 crates.io 版 ⇒ 官方 tauri 拉 gtk/tray-icon ⇒ `glib-sys` build script 失败（`cargo tree -i glib-sys` 实测链），改为**逐条核对** 8 条 fork 条目 + ability 段，缺哪补哪；同轮坐实 **`tauri-utils` 不该被 patch**（fork 用它自己的 2.9.3，插件要 crates.io 的 ~2.11.0，强统一则无解）。单测 768）
- **v0.39.206**：两件（**R-1 飞轮三件事从"要求"变"可断言"**——① 任务书把"写经验/记未命中/提 PR 草稿"拆成三条带命令与落档位置的红线（`notes --action append` / `diagnose --logPath` / `notes --action archive --to user|repo` + `pr --path .`），并写清"一轮跑完三样全空 = 飞轮没转"；② `ui_report` 与 `t2h:autoport_status` 增 `flywheelMissLines`/`flywheelPrFiles`/`flywheelEvidence`/`flywheelGap`（前后端两处一起加），缺口由纯函数点名；`docs/任务书规范.md` 纪律红线 8 → 9 条。单测 764）
- **v0.39.205**：两件（**deps 预测口径换成目标图**——`cargo tree --target aarch64-unknown-linux-ohos --prefix none --edges normal,build --offline` 优先，`Cargo.lock` 只在失败时兜底，落档新增 `graph{source,target,manifest,cargoCode,cargoError,note,packageCount}`，依赖屏显示数据源，`ui_report` 增 `depsSource`；对照开关 `LINGQU_DEPS_SOURCE=lock`。**实测**：hula 549/3 vs lock 954/28、dbx 793/3 vs 1117/19、EcoPaste 396/0 vs 717/21、rust-music 272/0 vs 476/12、m3u8dl 277/0 vs 540/16 ⇒ 旧口径的"不可用"有十几到二十几条**永远不会被编译到**。单测 761）
- **v0.39.204**：两件（**R-2 复跑 Recall 50%（N=2，未达标）+ 修掉"工具自己制造 E0428"**——`R2-PORT-009` 的 helper 块在 lib.rs 侧没有幂等判据，两次 apply 后 `install_panic_hook`/`resolve_app_data_dir` 各两份 ⇒ `E0428`，新增 `dataDirShimNeededOf` 守卫 + 单测；教训记 AGENTS：R-2 里"编译失败"要先分清是样本的还是我们的）
- **v0.39.203**：一件（**`pageLoaded` 假阴性**——`hilog -x` 全量 8000+ 行经 `executeWithOutput` 只回 40 行、且只抓一次快照 ⇒ 真渲染被判"未测"；改成**定向小输出 + 20s 预算内轮询**，m3u8dl `pageLoaded` false→true、launch unknown→pass，该样本 3/5 → 4/5）
- **v0.39.202**：两件（**能力桥沉淀成模板**——`skills/t2h-ohos-port/templates/{arkts_dispatch.ets,ohos_bridge.rs}`（十种能力 + 真实 `call_arkts` FFI + 唯一 tag 结果等待 + 边跑边写探针），`native-ui-bridge.md` 给"复制 → 改 cmd → 注册"三步，新增 `R2-PORT-027`（只报不写）；第二样本 **m3u8dl-tauri** 套模板后 Rust→ArkTS 管路通，印证"同步分支先写结果、不能预删"）
- **v0.39.201**：四件（**查透探针链路后，全局快捷键转 `app`，A4 能力位 80% 达标**——① 结果链路：同步 ArkTS 分支在 ack 返回**之前**就把结果写好了，而 `wait_result` 一进去先 `remove_file` ⇒ 把唯一那份删掉、然后等一个永不再出现的文件（120s 超时，判据就是日志里的 `pre_exists=true`）；② 日志时机：原先只在结尾一次性写 ⇒ 中途读到的永远是上一轮；③ 换成**运行唯一 tag + 不预删 + 边跑边写**后才看到真结果 `{"code":401}`——**401 是参数错误不是权限**，键码要取自 KeyCode 枚举（`CTRL_LEFT=2072` + `F1=2090`）⇒ 真机 `hotkey-registered`；能力位 `app` 15→**16**、`unknown` 1→**0** ⇒ **16/20 = 80%**；④ 沉淀 AGENTS §4-265（同步分支+预删=超时）/§4-266（日志要边跑边写））
- **v0.39.200**：一件（**查 `.d.ts` 定下全局快捷键真实签名**——事件是 `hotkeyChange`（文档里的 `key`/`hotkey` 都错）、`HotkeyOptions` 只有 `preKeys/finalKey/isRepeat?`；改写后 ArkTS 0 错误编过，但真机回读仍是旧值 ⇒ 当时如实留 `unknown`，不硬凑 `app`）
- **v0.39.199**：两件（**相机转 `app`；全局快捷键仍 `unknown`**——① 声明 `CAMERA` + 运行时授权（用户点允许）⇒ `getSupportedCameras()` 得 2 个设备、`createCameraInput().open()` 成功（`cam-open devices=2 granted=1`），注意 `createCameraInput` 是**同步**返回；② `inputConsumer.on('key'/'hotkey', …)` 两种事件名都编不过，按纪律留 `unknown` 并写清依据；能力位 78%→**79%**）
- **v0.39.198**：两件（**录音转 `app`、截屏坐实 `limit`**——① 声明 `MICROPHONE` + `requestPermissionsFromUser`（弹框点允许）⇒ `createAudioCapturer` 到 `state=2`（无权限时回 **6800301**）；② 声明 `ohos.permission.CAPTURE_SCREEN` 会让**安装直接被拒 `9568289`**（系统级权限，与剪贴板 `READ_PASTEBOARD` 同族）⇒ 记 `limit` 的硬证据，验完已撤声明并重新装机；能力位 72%→**78%**）
- **v0.39.197**：三件（**分享 / deep link / 音频播放转 `app`**——① 分享走 **Share Kit**（`SharedData` + `ShareController.show`），隐式 Want `sendData` 会回 `16000019`；② deep link 在 `module.json5` 的 skills 声明 `uris` 后 `aa start -U` 唤起，`onCreate` 落盘的 `want.uri` 与原文一字不差；③ 音频播放 `limit`→`app`：Rust 的 alsa/cpal 在鸿蒙没后端，但 ArkTS `AudioKit` 的 `createAudioRenderer`+`start()` 到 `state=2`——**“Rust 侧后端缺”≠“平台没能力”**；能力位 63%→**72%**）
- **v0.39.196**：四件（**保存对话框 / 系统通知 / keychain 转 `app`**——① 保存框补 `DocumentSaveOptions.fileSuffixChoices` 才弹窗（缺它会**静默返回空、连弹窗都不出**且 catch 不触发）⇒ 回 `file://` uri；② 通知先 `requestEnableNotification()` 再 `publish()`，以**活动通知数 active=1** 为准；③ keychain 用 `@kit.AssetStoreKit` 的 `asset.add/query`（不是 huks）；④ 分享试 `sendData` 回 `16000019` 仍 `unknown`；能力位 54%→**63%**）
- **v0.39.195**：一件（**逐项实测 `unknown` 的头两项，结论都是“没测通但知道卡在哪”**——保存框 `save()` 返回空数组且不弹窗（同通道 `select()` 正常、catch 不触发）、通知 `publish` 回 **1600004**（本应用通知开关未开）。两项都仍记 `unknown`、数字不变；新增 AGENTS §4-255/§4-256）
- **v0.39.194**：三件（**A4 从“工程自报窄清单”换成系统能力位全量矩阵**——① `src/capability.cj` 立唯一真相点 `capabilityCatalog()`（20 项 × Windows 现状 / 鸿蒙实测 / 处置），口径固定 **可用率 = app ÷ (app + limit)**、`unknown` 不进分母但要点名；② `t2h:capability` + `lingqu-cli capability` 出 `.lingqu/capability/<工程>.json`，`verify` 也带同一口径；③ 5 样本按 D-020 复核（均值 89%、人工介入 1.6 处/应用）；**新口径首测 54%**——正是 R-3 预言的“口径击穿”），文档见 [`docs/A4能力位矩阵.md`](docs/A4能力位矩阵.md) / [`docs/A4复核-5样本.md`](docs/A4复核-5样本.md)
- **v0.39.193**：一件（**`R2-PORT-026`：按 `Cargo.toml` 声明段门控“鸿蒙不编的 crate”注册点**——最隐蔽的是 `#[cfg(mobile)]`（鸿蒙的 `mobile` 也是 `true`）⇒ 属性收窄成 `all(mobile, not(target_env = "ohos"))`；干净 HuLa 由此从 4 处 `E0433` 变为交叉编译 `exit=0`、产物 18,284,944 B）
- **v0.39.192**：四件（**干净工程端到端一次抓出四个真缺陷**——024 挑错文件（`markdown_command.rs` 顶替了 `configuration.rs`）、008 写出与工程自带 `.cargo/config.toml` **冲突的 cargo 源**（连 `Cargo.toml` 都读不进）、同一文件多规则写回**互相覆盖**、dialog 移出鸿蒙依赖**从没规则化** ⇒ 补 `R2-PORT-025` 并把 022 扩成“桌面专属插件注册门控”）
- **v0.39.191**：一件（**鸿蒙启动期三连环做成规则**——`R2-PORT-022` `tauri_plugin_http` init EPERM ⇒ 只在桌面注册；`023` 日志 `TargetKind::LogDir` 不可写 ⇒ 改沙箱 `Folder`；`024` 配置走 `resource_dir()` 返回 `resource not find` ⇒ 并入内嵌 yaml 分支）
- **v0.39.190**：一件（**黑屏真因做成规则 `R2-PORT-021`**——`EntryAbility` 里 `super` 之前调 `getUIContext()` 在 webview 模式抛异常、async 生命周期吞掉 ⇒ `super` 执行不到 ⇒ `loadContent` 从不调用 ⇒ 整窗黑屏且不崩、无日志；另加 FP-027/028/029）
- **v0.39.189**：三件（**GTK 族根治走"改插件"路线**——① 三处根因逐条查实：`rfd` 被目标段拉进鸿蒙图（鸿蒙 `target_os = linux`）、`rfd` 的 `build.rs` 强制 `gtk3`/`xdg-portal` 二选一（两条在鸿蒙都不通）、`mobile.rs` 的 `init()` 在鸿蒙编不过；② 本地打补丁并在 HuLa 上验证：`cargo tree -i glib-sys` 空输出、debug/release 双 profile 0 错误、`.so` 里 GTK 符号 0、hvigor 出 HAP 无 ArkTS 错；补丁推到 fork 分支 `feat/ohos-target-support`（`da80998e`），PR 材料在 `docs/上游回馈-tauri-plugin-dialog-ohos.md`；③ 应用侧接 ArkTS `DocumentViewPicker`（代码可编译）；**真机功能未验**——曾记"picker 弹出已证"，
后经复查作废（`OnPageEnd` 全量计数 0，那版其实启动即崩、版面里的文件列表是残留窗口）；顺带两条坑入 AGENTS §4-251：桥装在 `setup_desktop()` 在鸿蒙是死代码（LTO 删掉，`.so` 里连字符串都没有）、沙箱 filesDir 是 `…/haps/entry/files` 必须由 ArkTS 回传）
- **v0.39.188**：三件（**"该动的手"前置 + 纪律写进任务书**——① 续跑实测：`resume` 指着 `port`，agent 却从没重跑 `port --apply`，201 次工具全在读源码、最后只写「迁移现状总结」⇒ `autoport --run` 起跑前若断点板 `next=port` 就**先由我们跑掉**（幂等、带备份），结果回投 `preStep`；② 任务书补两条纪律（续跑先重跑失败那一步、不许用总结代替动手），`任务书规范` §6 同步为八条；③ 按用户实测收紧 `devecocli`：禁止用它登录/签名/建工程——它弹的 `http://localhost:<端口>/callback` 是**它自己的回调**，命令退出后端口即关、必然「拒绝连接」；同轮实跑读数：`R2-PORT-020` 生效后 `build` 错误 **51 → 8**，剩 GTK 族（`cargo tree -i glib-sys` 确认上游 `rfd ← tauri-plugin-dialog`）；`cjpm test` **731/731**）
- **v0.39.187**：四件（**用 0.39.186 重跑 HuLa 干净源，抓到自己三处判据有偏差**——① **R2-PORT-019 误报**：它把上游工程 [dependencies] 后面那串 android/ios/linux/macos/windows 段全判成"插在 deps 中间"（`inDeps` 不复位），现在只判我们插入的 not-ohos **段体**；② **`autoport --run` 的结论与落档不符**：断点板 37%、build 失败、后四步未跑却写 `verdict=已完成`（只看退出码），现在读 `tasks.json` 并回投 `stepsDone/stepsTotal/nextStep`；③ **诊断归因被靠前的 warning 抢走**：51 个错误是 nix/libc 不认识 OHOS，却被归到 FP-016（pkg-config）⇒ 先只认 error 行 + 新增 **FP-026**；④ 反查真链 `nix 0.26.4 ← libwayshot ← screenshots`，它躺在 `not(any(android,ios))` 段里（鸿蒙也命中）⇒ 新增 **R2-PORT-020** 把该段收窄掉 OHOS；规则 19 → 20、指纹 23 → 24，`cjpm test` **730/730**）
- **v0.39.186**：一件（**HuLa 白屏收口：真因是 `Cargo.toml` 段作用域被插错**——`[target.'cfg(not(target_env = "ohos"))'.dependencies]` 被插进 `[dependencies]` **中间**，TOML 段一直延续到下一个段头，它后面的普通依赖全变成"非鸿蒙"⇒ OHOS 侧少编一批 crate，`.so` 43,044,752 B（正常 42,209,208 B）⇒ 装机后 `appspawn: exit with signal:6`、连入口第一行都没跑；新增**只报不写**的规则 **R2-PORT-019** 扫这种错位，规则数 18 → 19；判决链留作方法（换旧 `.so` 能跑 ⇒ `Name mismatch` 是告警不是根因；换参考 `Cargo.toml` 重编尺寸即复原），并沉淀到 AGENTS §4-249 / 开发环境 / 技能 `pitfalls.md`；`cjpm test` **726/726**）
- **v0.39.185**：一件（**两条判据不再与事实不符**——① `verify` 的 `launch` 不再宣称「首屏渲染」（空白截图也算有截图）；② `deploy` 落 `pageLoaded`/`pageLoadedKnown`（某行同时含 `OnPageEnd` 与 `200` 才算加载完成），`verify` 据此新增一档 `known && !loaded ⇒ unknown`，**没捕到页面加载完成就不许判「启动通过」**（旧落档缺键视为未知，不追溯推翻历史样本）；③ 取设备 UDID 时**点名设备**（多目标并存不带 `-t` 会回空）；④ 纠正上一版对白屏的错误归因——`Name mismatch` 是告警（能跑的 `.so` 也报），改走「隔离法 → 带 `create_dir_all` 的 beacon → `hdc file recv -b` 取日志」；`cjpm test` **725/725**。注：同期提交标题用过 0.39.180/181/182 三个编号，但 `cjpm.toml` 当时未递增，故并进本版）
- **v0.39.179**：一件（**签名不再让人手工绕圈**——① `sign --auto` 的 token 失效分支**自己起登录**并把授权链接写进 error / 落档 `needLogin`·`loginUrl`，界面一命中登录提示就**立刻**给可点入口（不等回合结束）；② 任务书把签名顺序钉成「体检 → `sign --auto` → 授权后重跑同一条 → `hap` → `deploy`」并写死三条反例（不许 DevEco 手工点、不许自己开浏览器、不许换方案）；③ **没连真机要提醒**：`t2h:env` 回投 `deviceCount`/`deviceSerial`/`deviceOk`/`deviceHint`，体检面板单列一行；④ `devecocli` 进任务书（原先只在技能里，agent 不会主动读）；`cjpm test` **724/724**）
- **v0.39.178**：一件（**OHOS 无 ALSA ⇒ 做成规则**——① 音频族（`cpal`/`alsa`/`rodio`/`mic-recorder`）新增确定性规则 **R2-PORT-018**：依赖自动挪进 `[target.'cfg(not(target_env = "ohos"))'.dependencies]`，幂等、带标记、可 `t2h:revert` 回滚；② 平台缺口与「降级没落地」分开判：新增 `platformLimitReasonOf()`，已知缺口（音频）记 `limit` 并写明原因、剔出分母，其余未落地仍 `fail`（§4-191）；报告风险段补 `limitNotes`；③ 鸿蒙知识库 MCP 进技能 `references/harmonyos-knowledge-mcp.md`，本机 `~/.cjh/settings.json` 已配、端点 200）
- **v0.39.177**：一件（**真机跑 HuLa 暴露的两件事**——① ⑤ 构建屏把「这一版没过」写成终局失败，AI 却仍在跑（用户原话「还以为停了」）⇒ 现在按监管态分档 `未通过（AI 正在处理…）` / `未通过（已停止）`，提示给两条出路，`ui_report.buildAiBusy` 可断言；② 交叉编译 `exit 101 / 3 errors` 全是 `E0433: cannot find module or crate `tauri_plugin_xxx``——`src-tauri/src/mobiles/init.rs` 的 `#[cfg(mobile)]` 用了只在 android/ios 段声明的插件，而鸿蒙的 `mobile` 也是真 ⇒ 新增指纹 **FP-025** + 任务书两条纪律（先 `port --apply` 再 `build`、E0433 收窄 cfg）；本次真机跑读数据实记录见进度记录）
- **v0.39.176**：一件（**交付面收口**——① 样本台账按 HTTP 200 逐个核实补齐移植版地址：cc-switch → `cc-switch-harmonyos`、habit-tree → `habit-tree/tree/ohos`、rust-music → 本轮新建的 `rust-music-ohos`，juCang 无仓则如实写「未单独开源」；② **`rust-music-ohos` 首发**：先补 `.gitignore` 挡住登录凭据 / agent 轨迹 / 本机 SDK 路径，再提交 63 文件（移植改动 + 8 步落档 + 真机截图 + export 清单）；③ README「现状」从 23,235 字符单格拆成逐版清单（57 行 / 55 个版本，严格倒序）。本轮无业务代码改动，单测沿用 719/719）
- **v0.39.175**：一件（**界面不再偷偷改落档**——① 点过「从头重跑」后 8 步落档被搬走却没人说，CLI 因此写出 3/8 假低分：现在归档写 `<工程>/.lingqu/archive-index.json`，一路带到 `resume` 的 `archived/archiveNote`、**报告 md+html 的「⚠ 归档提示」**与断点板常驻说明（`ui_report.resumeArchived` 可断言）；② 进 ⑦ 屏时前端拿 localStorage 的"最近工程"（本应用里恒空）自拼 1 个样本传给 `t2h:batch`，把 5 样本矩阵覆盖成 1：现在空输入**不传**，由后端按 发现顺序 决定，实跑前后 `matrix.json.rows` 5 → 6）
- **v0.39.174**：一件（**环境没就绪就不许开跑**——用户在新机器上点「一键迁移」，体检列出缺 6 项工具链却没人拦，agent 一路撞 127/编译失败白烧整轮；现在体检项抽成唯一定义处 `envChecks()`、新增 `autoportEnvBlockOf(items, scope)` 按 scope 判必需项，缺项就**拒跑**并回投 `envBlocked`/`envMissingDetail`（每项带下载链接，界面给**能点**的「打开下载页」，走 `t2h:open_url`）；同轮把「为什么停」卡改成可操作、任务书补「读状态先跑 `resume`」；实跑 `envBlocked=1` 且日志无 `autoport-started`）
- **v0.39.173**：一件（**随包的 CLI 没 strip**——0.39.172 的包 74 MB 里有 39.6 MB 是带了调试信息的 `lingqu-cli.exe`；补 `strip`（失败回退 `llvm-objcopy`）后 **39.6 MB → 14.2 MB**、包 **74 MB → 50 MB**，并把 `PACKED_CLI_SHA256` 改成算"要嵌进去的那份"，否则运行期会自己发的包自己验不过）
- **v0.39.172**：两件（**一键迁移第一步就 127**：① 任务书给的是 Windows 反斜杠路径，未加引号粘进 bash 时转义把盘符后的字符吃掉，命令名成了 `C:Users…` ⇒ 新增 `bashPathOf()`，给 agent 的路径一律 `C:/…` 正斜杠；② 包里那份 39 MB 的 `lingqu-cli.exe` 是**动态链接**的，干净机器上缺 `libstdx.crypto.crypto.dll` 直接起不来（exit 127）⇒ 打包脚本把 CLI 静态化（`--static --static-std` + 静态桥），并用「先编空资源表的桥 → 编 CLI → 再生成真资源表」绕开鸡生蛋；干净 `LOCALAPPDATA` + 最小 PATH 实跑 `rc=0`、`done=8/8`，包 74 MB）
- **v0.39.171**：一件（**新机器上体检整条失败**——用户把 0.39.170 的单文件包放到干净机器上，体检直接回 `command failed: CryptoException: Can not load openssl library or function SHA256_Init` 并判「没找到可用的 cjh」；根因是 `wire()` 里 **OpenSSL 预加载排在内嵌释放之前**（新机器上装机目录还空着 ⇒ 算 SHA256 必抛），且 `sha256FileHex` 的 `digest` 露在 `try` 之外把异常冒到 `t2h:env`；现在**先释放再预加载**、算不了只回空串并单独报原因，体检的 cjh 项按原因分档；干净 `LOCALAPPDATA` 实测：释放 6 件、`openssl: preloaded`、`envTotal=9 / envOk=9`）
- **v0.39.170**：两件（**单文件包补上 `lingqu-cli`**——以前包里只有一个 `main.exe`，新机器上 agent 只能撞 `lingqu-cli: command not found`（exit 127）然后原地摸索二十多轮，现在 CLI 作为 PE 资源随包、首次用时释放到 `%LOCALAPPDATA%\lingqu\cjh` 并按 `PACKED_CLI_SHA256` 校验（不符不执行），且 `autoport_start` 发现它不在手就**直接拒跑**并给三条修法；**环境体检补下载指引**——每条缺失都写「装什么 / 去哪下 / 装完怎么指路」，并新增 `lingqu-cli` 一项，界面「缺 N 项」里终于看得见这致命的一项；顺带把「上次工程」恢复从 Bool 升成三态 `empty/missing/ok` 并回投 `lastProjectSrc`（读的是哪份文件的绝对路径），已删除的工程不再被带回）；同日续：`.lingqu/ui-report.log` 改**追加写 + 8 MB 滚动**（此前自 11-19 起停在 83 MB、探针中间序列全丢），写失败并进快照（`logOk/logErr`）；并**真打一次单文件包**（46 MB）验证三项：`%LOCALAPPDATA%\lingqu\cjh\lingqu-cli.exe` 被释放且 SHA256 与内嵌指纹一致、包内 `t2h:env` **9/9 就绪**、`autoport_start` 任务书里 CLI 路径指向该释放件（裸命令名 0 处）
- **v0.39.223**：一件（**真机复验把 `platform-api` 的两处假 fail 拽出来**）——新设备（`192.168.3.13:46163`）上跑完整条链路（装启成功 + 主进程与 `:render` 都存活 + `#FOREGROUND` + `OnPageEnd 200` + 截图是真实界面 + `probe --auto` **4 pass / 0 fail / 4 unknown** + `verify` **85%**），复验中发现判据既不认「`use` 声明不是调用点」也不认「`#[cfg]` 挂在 `mod` 上」（EcoPaste 的 `link.rs:4`/`storage.rs:11`/`tray/mod.rs:15` 是 `use tauri_plugin_opener::…`，`apps_registry.rs:358` 整块在 `#[cfg(target_os = "macos")] mod macos` 里）⇒ 缺口 **3 → 1**、`Command` 13/13 与 `opener` 6/6 转为落地，剩下 `clipboard-rs` 是**真缺口**（真机 `records=0`、声明 `READ_PASTEBOARD` 拒装 `9568289`），可用率 **85% 不变**（判据变准不虚增）
- **v0.39.166**：一件（**门禁 ③ 不再被 CLI 空转卡死**）——判清"是谁在挂"（`--version` 同样 `rc=124`；重定向/不重定向/stdin 接空文件三种写法全超时；**PATH 内容决定失败形态**）⇒ `run_capture` 支持 `CAPTURE_TIMEOUT`，门禁 ③ 有界执行、`rc=124` 判 **`check:SKIP`**（环境不可判定，既不冒充 PASS 也不冒充骨架漂移）；同轮把 HuLa 的前端真重嵌一遍，发现指纹闸**只比了 `assets/` 下 3 个键**（产物在 `dist/static/js/`，302 个文件一个都没进比对）⇒ dist 键放宽到"凡子目录资源都收" + `assetMarkersOf`/`extractAssetKeysWith`，并修掉放宽后暴露的两个假象（`@` 不在 key 字符集、扩展名等长时取最早那个）⇒ `matched=447 / stale=0 / missing=0`
- **v0.39.165**：四件（**判据与说明书"脱节"的收口**）——①「前端怎么重嵌进 `.so`」这条顺序原先只写在 `AGENTS.md` §4-195（cjh 不读）⇒ 任务书新增「前端资源必须编进 `.so`」小节（原因 + `pnpm build` → `touch tauri.conf.json` → 重跑 build 三步 + 判据 `assetDiff.matched>0` + 两条死路），闸门文案改成**直接给可照做的三步**而不是反问"顺序对吗"，技能同步；② `platform-api` 的相关性护栏**只在第一跳把关**（0.39.162 把它无差别用在每一跳 ⇒ EcoPaste 的 `app_data_dir → bootstrap_dir` 被判成「8/10 没落地」），修后 **10/10 落地**、缺口 4 → 3、可用率 85% 不变（诚实：变准不虚增）；③ `t2h:hap` 在 Windows 没开开发者模式时自动改用 **`--no-link`（复制代替符号链接）** 重装依赖，并把 ohpm 的真因抬进闸门（旧落档只有 `errorCount=0 / firstError=""`，agent 只能自己瞎摸）；④ HuLa 的 `pkg-config` 报错查清**两种成因**——真凶是 `rfd ← tauri-plugin-dialog`（tauri/tao/wry 早已 patch 到 fork），新增 `R2-DEPS-016/017/018` 三族规则（对话框 GTK / 音频 ALSA / 截屏 Wayland），HuLa 从 `exit=101 / 错误 2` 收敛到 `exitCode=0`、`libhula_app_lib.so` **18,703,376 B**
- **v0.39.161**：一件（**R2-PORT-009 补 `&AppHandle` 版 helper，改写扩到其他 `.rs` 模块**）——其他模块（`cache.rs` / `commands/*.rs`）拿的是 `&AppHandle`，塞给收 `&App` 的版本类型不符，所以 lib.rs 之外那些裸 `app.path().app_data_dir()` 一直改不掉（真机上文章/视频缓存写不可写路径）；现在按**文件签名**选 helper（先判 `AppHandle`——`&tauri::App` 是它的前缀），判不出就保持原样不猜，并逐文件备份 + `modules/manifest.txt` 让回滚成对
- **v0.39.160**：一件（**修掉 `platform-api` 的误报**）——`PlatformInput.fallbackLanded` 过去只有 `probe.json` 的 `platform:<名>` 能改写、**从没静态计算**，且判据以前只按"碰到它的命令"或"首处命中点"，多处命中点盖不全（juCang 现场：`app_data_dir` 5 处里 3 处真没落地，而 helper 与 setup 那两处是落地的）——**所以这不是误报，是查出真缺口**；现在按 `platform[].sites` **逐处**读源码、走既有的"桌面专用不算缺口 / 函数内有落地鸿蒙分支不算缺口 / 沿 helper 追两层"判序，纯函数 `platformLandedNoteOf` 把"判不了"与"空壳"分开写
- **v0.39.159**：一件（**`probe --auto` 的结论终于有人读了**）——探针按「按钮文本」记的条目前没有任何消费方（`verify` 只读 `platform:`/`event:`），于是「probe 完再 verify」是空操作；现在 `verify` 读 `features` 的非前缀键生成 `feat:probe:<文本>` 条目，`category=smoke`、verdict 用实测值、**不进 A4 分母**（D-020）
- **v0.39.158**：一件（**无界面轮第一次带着真机跑通**，并修掉一条误导日志）——`autoport --path .`（任务书 28,242 字符、真机在线口径、经验 3 条）→ `--run`（`done / 0 / 139s / tools=75 / rounds=41`，跑中 `--status` 读到 `running/跑着/38s`）→ **`verify` 重建为 83%**（7 项：通 5 / 失败 1 / 未测 1），把 17:09 被压到 50% 的降级记录修回来；顺带修掉"校验失败一律写 `vendor SHA256 不符`"——实测错的是 11-02 那份旧**部署副本**，随包二进制与清单一致，日志现在打路径
- **v0.39.157**：一件（**`autoport --run` 设备离线时不再白烧一轮**）——起跑前过离线闸门（纯函数 `autoPortOfflineGuardOf`）：设备不在线默认拒绝并说清怎么连，真机项因此不会被 `verify` 重新记成 `unknown`（juCang 83%→50% 那次的教训）；确实要离线跑就加 `--allow-offline`
- **v0.39.156**：两件（**真机「白屏一闪就退」定位到根因，并把规则补上**）——① 根因是 `app_data_dir()` 的**第二处裸调用**：`R2-PORT-009` 只注入 `resolve_app_data_dir` helper、不改写已有调用，而鸿蒙上裸 `app.data_dir()` **不报错却返回不可写路径** ⇒ 开 SQLite 失败 ⇒ setup 返回 Err ⇒ 进程 abort（`exit with signal:6`），hilog 一行线索都不留；现在规则在"helper 已存在但仍有裸调用"时也落改写（跳过 helper 自身函数体、幂等）；② `R2-PORT-010` 接线顺序改成**先建目录再装 panic hook**（反过来时崩溃那一刻 hook 连日志都写不进去）；真机 A/B：只加窗口 label 仍 abort，改这两处后 `OnPageEnd 200` + 主/render 进程存活
- **v0.39.155**：一件（**无界面轮终于有"眼睛"**）——`autoport --run` 真起一轮并把观测落 `.lingqu/agent/cli-run.json`（state/elapsed/tools/lastTool/rounds/verdict）与 `cli-run.log`（cjh 的 stderr 进度原文）；`autoport --status` **只读**回看（绝不重跑），超预算+2 分钟还没终态就说「看起来已中断」（一直显示"跑着"就是 §4-136 那种第三态缺失）；纯函数 `cjhProgressOf` / `cliRunVerdictOf` + 两个单测；顺带修掉**CLI 数值/布尔参数"传了等于没传"**（`--minutes 6` 落成 40、`--max 3` 落成 8）：`argvToJson` 把值存成 `JsonString`，而 `argInt`/`argBool` 只认 `JsInt`/`JsBool` ⇒ 静默回落默认值；新增 `intArgOfText`/`boolArgOfText` 让两种形态都认
- **v0.39.154**：两件（**设备离线不许把"没跑"写成"没过"**）——① `deploy` 在"没有可用设备"时照样写落档，把上次真机装启成功的记录盖成 `deviceCount=0/install.ok=false`；现在直接返回 `ok=false` + `recordKept=true` + 下一步提示，**不改写**落档；② `verify` 读那份被盖的档，把 `launch` 判成 **fail（「没装上」）**，实测把 juCang 的 83% 压成 50%；现在 `ChecklistInput.deviceOffline` 由活的 hdc 判定，离线时 `launch` 落 `unknown`（不是失败），并按纯函数 `verdictUnderDeviceOfflineOf` 与上次落档合并：**上次 pass 沿用**（真机证据不丢）、本次 fail 降 unknown（没设备判不了"装不上"），只动 `launch/frontend/events` 三个真机依赖项
- **v0.39.153**：一件（**`lingqu-cli autoport` 把"跑一轮迁移"从界面里解耦**）——新增无界面入口：准备现场（装技能 + 写工程 `AGENTS.md` 并把 cjh 工作区切过去）→ 用**同一个** `buildAutoPortDirective` 生成任务书并落盘，回包给出 `directiveChars`/`lessonsDigestItems`/`device`/`promptAscii`/`kickoff`/`runHint`；无界面轮的提示词**强制纯 ASCII**（cjh 把 prompt 当 argv，Windows 上非 ASCII 直接崩，AGENTS §4-119），中文全留在任务书里；界面「一键跑」仍拒（它会起一整轮 agent 并改工程）
- **v0.39.152**：一件（**门禁 ③ 的"必红"归因被实测推翻**）——同机同 PATH 下框架 CLI `--version` **30/30 成功**、`sync` **3/3 成功**、`./scripts/test.sh -s` 的 `[0/5] sync` 与 `[3/5] check` 都 PASS ⇒ 它是**偶发**（安全软件拦进程创建那一族），不是"Git Bash 起不来"；`scripts/test.sh` 新增 `run_capture_retry`，只对 `126/127`（根本没起来）重试 3 次并在 PASS 行标注"第 N 次才起来"，命令真跑起来但自己失败仍判红
- **v0.39.151**：两件（**真实跑一轮 autoport 抓到两处判据缺陷**）——① 任务书教 agent「每撞一次坑先落经验」那条命令**少写了 `--action append`**，且 `--body-file` 不被识别、`--rule` 压根没实现，于是它落进只读分支、回 `ok:true` 而 `count:0`（**什么都没写却报成功**），`archive --to user` 也因为缺「入库」行永远归档不出东西 ⇒ 用户级经验本永远空；现在 `--body-file` 作别名、`--rule` 写成条目里的「入库：」行、缺 `--action` 却带写入参数时**明确 `ok:false`**；② `hdc list targets -v` 里 **`Offline` 的目标被当成「真机在线」**（真凶是 state 取成了行尾的 `hdc`）⇒ 任务书写「真机在线 ⇒ deploy/verify/probe 都要跑」，现在 `HdcDevice.usable()` 把 `Offline`/`Unauthorized`/`Unknown` 判为不可用，`onlineHdcTargetsOf` 统一供合并/选设备/迁移起始判据使用；另修摘要截断处无标记（`clippedUtf8Of` 截了加「…」）
- **v0.39.150**：一件（**已入库经验随任务书下发**）——`~/.lingqu/flywheel/lessons.md` 攒下的经验过去只服务本工程（下个工程从零再撞一遍），现在 `t2h:autoport_start` 每轮把它压成摘要（每条一行「**标题**：修法（入库：FP-021）」，**限 8 条 / 1800 字节**、按完整字符截断以免切坏中文）拼进任务书的「## 已入库经验（跨工程，先看这里）」，没有经验时整节不出现；通道比过技能（≤1.6.18 技能区有上限、超出静默丢弃、按需读）与用户级指纹（只收唯一报错串）都盖不住「形态选择」类经验 ⇒ 只有任务书每轮必读；另加 `lingqu-cli notes --action digest` 回显"任务书会带的那份摘要"，`t2h:autoport_start` 回投 `lessonsDigestItems`/`lessonsDigestChars`/`lessonsSource`
- **v0.39.149**：一件（**真机明明连着却被判「没有设备」**）——`liveHdcTargetsText` 原来只跑 `hdc list targets -v`，而它在无线调试下**偶发只列 COM1/COM2 串口噪声**（同一时刻 `hdc list targets` 有 `192.168.3.13:46163`）⇒ 任务书写「真机不在线」⇒ agent 去启模拟器；改为纯函数 `mergeHdcTargetsTextOf`（`-v` 有设备就用 `-v`，否则回落纯列表）+ `LINGQU_DEVICE=<ip:port>` 探测前自动 `hdc tconn`，任务书补**设备优先级：真机 > 模拟器兜底**（用模拟器须标明「非真机」、真机项仍记未测）与「聊天窗口里的地址不会自己生效」
- **v0.39.148**：一件（**探针取目标工程改成「等 env 就绪」**）——`LINGQU_UI_PROBE=autoport` 固定 2.6 s 取 `__scanPath`，env 慢就退回「上次工程」（实测把 23,776 字符任务书发给了 dbx 而不是 juCang）；现在等 `__envLoaded` 再定目标，并留 `__probeTargetSrc` 当判据
- **v0.39.147**：一件（**随包 cjh 升到 v1.6.24**）——Windows exe 与官方附件逐字节一致（digest `c5372e72…`）、Linux 包内 `cjh-linux-x64` `bbec6eb5…`，`cd vendor/cjh && sha256sum -c SHA256SUMS` 六项全 OK、`--version` = `cjh v1.6.24`、`--mock` 全链 `FINAL-DONE`；**随行 DLL 沿用 1.6.23 那份**（判据：导入表里**没有** runtime/boundscheck、把这四个 DLL 挪走 `--version` 照跑，真正按名字 `LoadLibrary` 的只有 openssl 两件且 1.6.18 起逐字节未变）；上游 1.6.24 的三件正好对着 D-015——**写域封堵**（`task` scope 不再被 bash/MCP/插件绕过、子代理失败不再冒充成功）、**只读工具回合内缓存 + DAG 写域按 glob 判重叠**（省轮次）、**`usage.model_ms`/`tool_ms` 可观测**（判预算花在哪）
- **v0.39.146**：两件（**随包 cjh 升到 v1.6.23** + **note-gen 移植版入仓**）——包哈希与官方 `SHA256SUMS-v1.6.23.txt` 对过（win `0a083426…`、linux `1bf6a2d2…`），六个文件的清单与 `src/cjh_host.cj` 常量同步改（`libcangjie-runtime.dll` 也跟着换了），`cd vendor/cjh && sha256sum -c SHA256SUMS` 全 OK；**cjh issue #16 实测已修**——`--web` 模式现在注入 `AGENTS.md`（探针 marker 命中 YES），技能改成**渐进披露**（prompt 只有索引，正文按需 `skill_load`），`/api/skills` 增 `injected`/`reason`、新增热加载 `POST /api/skills/reload` ⇒ 上一轮那条「技能区 6,000 字节上限」**只适用 ≤1.6.18**；同轮把 note-gen 的鸿蒙移植版收进仓 [**qq8864/note-gen-ohos**](https://atomgit.com/qq8864/note-gen-ohos)（8 步 8/8、移植验收 83%、signed HAP 34.8 MB、真机截图在 `ohos/screenshots/`、`.lingqu/` 落档随仓）
- **v0.39.145**：一件（**技能改「索引 + 按需读」，并实测出 6,000 字节技能区上限**）——`skills/t2h-ohos-port/SKILL.md` **14,096 → 5,503 字节**（安装件 13,738 → 5,995），细节下沉到 **10 份** `references/`（共 93,643 B，**不进提示词**，按需读）：新增 `device-probe.md`（真机功能自测闭环六步与判定口径）与 `cli-and-selfcheck.md`（`lingqu-cli` 全量命令、中文走文件、`devecocli` 自装与边界）；`description` 改成触发式写法（把"移植到鸿蒙 / 适配 HarmonyOS / 打 HAP / 装真机 / 9568322"写进去）；**实测发现** cjh 的技能区上限约 **6,000 字节**：超出即截断、**排在后面的技能整份丢失**，而 `GET /api/skills` 仍对每份回 `enabled: true`（已回投 cjh issue #16；纪律入 `AGENTS.md` §4-214——短判据进 `SKILL.md`、长细节进 `references/`，否则等于把别人的技能挤掉）
- **v0.39.144**：两件（**reference 陈旧有了判据 + 技能指针改可达**）——`references` 是逐份另拷的，而旧判据只比 `SKILL.md` 正文哈希 ⇒ 正文没变时它们会静默陈旧（实测：安装件停在 11-21，`native-ui-bridge.md` 9,576 B vs 仓里 15,818 B、`startup-and-first-screen.md` 整份缺失，而 `t2h:skill status` 一直报 `installed`）；现在逐份比 SHA256，正文一致但任一份缺失/不同即 `outdated` 并点名到文件（重装前 `refDriftCount=4` → 重装后 `installed / 0`，`sha256sum` 独立核对 8 份全 OK）；同时任务书那句「先读技能」原来是**相对路径死链**（agent 的 cwd 是目标工程，实测那目录在样本工作区不存在），改由 `skillRefPointerFor(...)` 生成绝对指向；**上游**：cjh `--web` 模式按源码未把技能正文与 `AGENTS.md` 注进提示词、也没有热加载 ⇒ 已提 cjh issue **#16**，本项目的"新经验"通道因此定在任务书（每轮重下发）+ `.lingqu/notes` 落档
- **v0.39.143**：一件（**任务书补「同名 IPC shim」与「ACL 编译期烘死」**）——「原生 UI 能力」同小节加第 6/7 条：前端调的是 `@tauri-apps/plugin-<x>` 而鸿蒙把该插件排除时，必须补**同名插件 shim**（插件名/命令名 + `build.rs` 的 `InlinedPlugin` + capabilities 三处联动，`R2-PORT-017` 会点名）；被 `not allowed by ACL` 拒时别只改 JSON——ACL 是**编译期**烘进二进制的，先核实际窗口 label，再 `touch src-tauri/build.rs` 强制重跑 build script，必要时用 `debug-assertions` 拿三维明细（条款数仍 21，只改文案）
- **v0.39.142**：一件（**导出改分块拷贝**）——`copyTreeInto` 从「整文件读进内存」换成 1 MB 缓冲的分块读写（`File(src, OpenMode.Read)` + `File.create(dst)`），46 MB 的 jar 不再是坎；末块边界收成纯函数 `exportWriteLenOf` + 单测；探针兜底上限可配（`LINGQU_EXPORT_PROBE_MS`）并实测到超时分支；**实跑读数**：`exportOk=true / 8683 文件 / 257,526,499 字节`（此前每次卡在 913），15 秒上限那条给出「导出超过 15 秒仍未结束」
- **v0.39.141**：一件（**任务书补「平台 API 降级落地」**）——`directiveClauses` 20 → **21**：先把"空壳"定义写死（`Ok(None)`/`Some(None)`/`return None`/`todo!()`/返桌面路径都算没落地），再给 dbx 实测那 10 类的**逐条落法**（沙箱根 `files`、`temp_dir`→`files/tmp`、`Command` 能不用就不用、`opener` 走 Want 桥且沙箱目录三方打不开→登记 limit、`clipboard` 自动采集登记 limit），最后给复验判据（改完必须 `verify` 复跑到 `platform-api` 的 `verdict` 变 `pass`/`limit`；`probe.json` 的 `platform:<符号>` 压过静态推断；不许删条目——那会改分母，D-020）；`docs/任务书规范.md` §3 同步；**这条按 D-015 只补说明书、不代写样本代码**
- **v0.39.140**：一件（**导出改后台任务**）——`t2h:export` 只起后台线程立刻返回，新增只读命令 `t2h:export_status`（`running/done/exportFiles/exportBytes/current/idleSecs/verdict/exportErr`，绝不重跑导出），拷前拷后各回投一次进度，停滞判据是纯函数 `exportStallVerdictOf`（60 秒无新文件 ⇒ `stalled`）；复验：界面不再无限转圈，而是**点名到文件**的失败（`当前停在 agents/drivers/transwarp/libs/inceptor-sdk-transwarp-6.1.0-SNAPSHOT.jar`，913 个 / 19,873,115 字节）⇒ 根因收窄到「应用进程里整文件读进内存」这条路（同工程 CLI 拷同一文件无事）；**未修**：改分块流式拷贝后才可能拿到 `exportOk=true`（`AGENTS.md` §4-211）
- **v0.39.139**：一件（**⑦ 屏导出装上探针**）——`LINGQU_UI_PROBE=export` 进 ⑦ 屏点按钮、轮询结果（上限 5 分钟）并回投 `export-final`/`export-timeout`，`ui_report` 增 `exportOk/exportTries/exportFiles/exportBytes/exportDir/exportErr`（前后端两处一起加）；**探针第一轮就抓到真缺陷**：经 IPC 的导出卡在 **913 个文件 / 21 MB** 不再前进、promise 永不 settle（目标换到 E: 盘一样卡；同工程 CLI 却成功 8683 文件 / 257 MB）⇒ 待改成后台线程 + 进度回投（`AGENTS.md` §4-211）
- **v0.39.138**：一件（**真机 Picker 打通**，只改文档）——dbx 整份重编（45m48s、`libdbx_lib.so` 97,314,840 B）→ signed HAP 99,631,380 B → 无线真机部署 → `aa force-stop`+`aa start`（pid 56227 → 57095）→ 点「浏览」弹出系统 `DocumentViewPicker`（版面 bundle 变 `com.huawei.hmos.filemanager`）→「已选 (1/1)」→「打开」→ 应用「文件路径」回填 `/data/storage/el2/base/haps/entry/files/imported/<文件名>`；**归因未坐实**（按 tauri 源码 `platforms: ["openHarmony"]` 本该生效，更可能是编译期 ACL 没刷新），已入 `AGENTS.md` §4-209
- **v0.39.137**：一件（**导出移植成果**）——`lingqu-cli export` / `t2h:export` / ⑦ 报告屏按钮三条入口把迁移后的整个工程复制到 `%USERPROFILE%\lingqu-migrated\<工程>-<日期>-<序号>`（`LINGQU_MIGRATED_DIR` 可覆盖），排除 `node_modules/target/dist/oh_modules/.git/.lingqu`、`gen/ohos/entry/libs|build`、`.so|.hap|.dll|.exe` 等产物，附 `MIGRATION.md`（怎么 build/hap/sign/deploy/verify）与 `migration-manifest.json`，落 `.lingqu/export/<工程>.json`；**验收通过（无 fail）时自动导一次**；dbx 冒烟实测 8683 个文件 / 257 MB / 跳过 32 条 / `verifyRate=83`
- **v0.39.136**：三件（**dbx 首次推到真机**）——**前端指纹闸两处误报修掉**（`.so` 里的前端键是合并字符串池、相邻两条常常没有 NUL：粘连会造出误判的 `stale`、键后粘着别处正文会造成误判的 `missing`；改按 `assets/` 切段 + 段内取最长扩展名截断 ⇒ `matched=599 / stale=0 / missing=0`）；**`crate::dialog` 的 ArkTS Picker 半边补齐**（`DocumentViewPicker` 异步 ⇒ 形态 B：ArkTS 先回 `{pending}`、选完写一次性文件、Rust 100 ms 轮询；选文件回**沙箱副本**路径、目录非 2in1 如实 `ok:false`）；**「自动签成功却判没过」修掉**（`sign --auto` 落档没有 `check` 段，新增 `signStepOkOf` 认三种出口）⇒ dbx **8 步 8/8**、移植验收 **80%**；**真机「起来即崩」已定性**（`panic=abort` + panic hook 从未安装导致零线索；补早期 hook 后一次取到真因 `Failed to prepare app data dir: PermissionDenied`——`dirs::data_dir()` 在鸿蒙是桌面口径路径、`create_dir_all` EPERM），**已修复并复验**（进程 + `:render` 进程存活、`#FOREGROUND`、截图为 DBX 真实「新建连接」界面）；并逐轮修掉随之暴露的**黑屏**（`defaultPage` × 窗口 label 是一对相互牵制的开关：`defaultPage:false` ⇒ `SetUIContent timeout` 停在启动占位；label 用默认 `main` ⇒ 与 ability 默认页撞车 `a webview with label 'main' already exists`；最终取 `defaultPage:true` + label `dbx-main`）
- **v0.39.135**：两件（**dbx 攻坚：交叉编译打通**）——**GTK 链真凶是 `tao` 不是 wry**（`glib-sys ← atk ← gtk ← tao ← tauri-runtime-wry(fork)`，且 `[patch]` 写在 workspace 成员会被 cargo 完全忽略，必须挪到根 + `tauri×7`/`wry`/`tao` 三样一并 patch）；桌面专属依赖逐个摘出鸿蒙（**openssl→rustls、secret-service、rfd→系统 Picker 抽象层、tray/menu、updater、window-state、deep-link**）⇒ `libdbx_lib.so` **97 MB** 产出、`t2h:build` 修复两处误报（加 `--lib` 只编 cdylib；**尊重工程 `build.target-dir`**，`.so` 定位与产物闸同口径）
- **v0.39.134**：三件（**移植报告不再给出与实测不符的结论**）——平台能力的**实测结论压过静态推断**（`probe.json` 的 `platform:<符号>`，剪贴板桥"写了代码"不再自动算通过）、**失败项原因进报告**（正文直接写「实测原因：…clipboard-rs…」）、扫描层 `R3-015` 文案同步成最终结论（**不可用 + 需 `READ_PASTEBOARD` + `9568289`**）⇒ **EcoPaste 可用率 100% → 85%（6/7）**，如实暴露"剪贴板历史在鸿蒙三方应用做不了"
- **v0.39.133**：四件——`events` 判据从"写死 unknown"改成**实测通道**（真机切开关取证）、AI 路径补**设备口径**（不再出现"跑完 8 步全绿却说未连接真机"）、**路径类 API 进扫描分母**（`app_log_dir`/`app_local_data_dir` 等）+ `cfg!` 宏形态入判据、真机证伪「沙箱目录能被文件管理器打开」（三条路：被 WPS 接走 / 仍给 WPS / 弹"暂无可用打开方式"）⇒ 改为如实提示路径并登记 limit
- **v0.39.132**：两件——**平台 API 判据沿 helper 追两层**（EcoPaste 的 `app_data_dir → bootstrap_dir` 间接落地不再被冤枉成空壳：platform-api 从「5 处 / 2 处空壳」变 limit，移植验收 **66% → 80%**）与 **`tauri_plugin_opener` 接 ArkTS Want 桥**（`ohos_bridge.rs` + 4 处调用点鸿蒙分支 + `EntryAbility.ets` 分发器，`cargo --target …ohos` 与 hvigor 两道都过）
- **v0.39.131**：两件——**随包 cjh 1.6.18**（官方发布产物换血，Windows 侧五件套 SHA256 逐条核对、`--version` 与 `/api/health` 实测 `1.6.18`、引擎单实例 524 ms 拉起）与**真机设备键修复**（设备换无线调试后 `probe`/`verify` 拿落档里的 USB 序列号跑不动，现以在线目标为准；修后 `probe` 实测 7 pass / 0 fail / 1 unknown、采证截图真实落盘）
- **v0.39.130**：三件——**随包 cjh 1.6.13**（MCP Streamable HTTP 传输，本仓 PR #13 已合入上游）并**接入华为开发者知识库**（agent 会话内实调 `searchDocuments`/`getDocumentsById` 检索鸿蒙官方文档闭环）、任务书新增「**插件不满足：三层适配优先于降级**」与「**鸿蒙知识库优先于记忆**」两条纪律（外部反馈采纳）、技能补 `plugin-adaptation.md` 配方清单（实测 4/推断 6/limit 4）
- **v0.39.129**：在 Linux 侧补三件——`app_data_dir` 判据**沿 helper 追一层**（0.39.128 唯一没修的判据缺陷，EcoPaste 假 fail 的另一半）、`R2-DEPS-015` 回填 CMake 系 C 依赖（`aws-lc-sys`）、R-1 监管态提醒（连撞 ≥2 步而 notes 空时界面说出来）——并适配框架 2.4.0 的 `readBytes` 接口
- **v0.39.120**：**R-1 零干预轮首次实跑取证：三个验证点全部未达成**（EcoPaste 26 轮后因模型账号 402 余额不足终止，八步停 3/8；`notes`/`diagnose`/`pr` 三个目录全空 ⇒ 机制在位但 agent 不会自己用），如实记档不修口径
- **v0.39.119**：把「国内直连 crates.io 卡死」沉淀成**默认镜像**（`R2-PORT-008` 生成的配置带 rsproxy）+ 指纹 `FP-024`
- **v0.39.118**：把 PR 提交凭据改成**多源探测**（`LINGQU_GITCODE_TOKEN` / `GITCODE_TOKEN` / `ATOMGIT_TOKEN` / `GH_TOKEN` 任一），探测不到时**不再静默退化**、当场给出三条可操作的开启路径（含"不授权也能自己提"）
- **v0.39.117**：**首次真跑 R-2 规则库压力测试**（3 个未归纳样本：盲跑 `deps` 出预测 → 真实交叉编译对照）：抓到 1 个真 FN（`libdbus-sys`，已回填新规则 `R2-DEPS-013` 并补 FP-016 归因），另 2 个样本卡在环境关（样本自带的过期 SDK 路径、C 依赖缺 target CC）⇒ **crate 级分母只有 1，Recall 0/1，如实记为未达标**
- **v0.39.116**：给指纹库装上与规则同款的判据——保留空位（`FP-008/009`）下的编号连续、marker 不撞车、`rule` 档必须指向已登记的 `R2-PORT-*`、四份现状文档的条数与编号**双向**对齐（文档引用不存在的编号也红），`docs/需求追踪.md` 里陈旧的两处指纹条数因此被当场纠正
- **v0.39.115**：把「改造规则到底是哪几条」收成**单点清单**（`src/port/rules.cj`）并用读真实源码/文档的单测钉住——条数或编号一旦漂就红；**已按 A4 新口径（只数移植项）重跑**：habit-tree **100%**（5 项：通 4 / 免判 1）· m3u8dl-tauri **100%**（5 项：通 4 / 免判 1）· rust-music-3 **80%**（历史落档 6 项：通 4 / 未过 1 / 未测 1；样本源码已不在本机）· note-gen-2 **83%**；三个样本那 1 条失败同源——命中的平台 API 在 `#[cfg(target_env="ohos")]` 分支里是 `Ok(None)` 空壳，属**待落地的降级项**。0.39.106 修掉一处会让样本分数偏高的误判：扫描器只认 `src-tauri/`，扁平布局工程（rust-music-3）五类清单恒为 0 ⇒ 分母缩成 3 项、可用率算成 100%
- **v0.39.100**：修掉「`.so` 就在盘上却报没产出」的产物闸误报（现在期望产物名优先，note-gen-2 的 ⑤ 构建第一次整条通过）；0.39.104–0.39.105 修 ⑥ 验证屏的分类与折叠：`smoke` 项不再混进移植主行（主行 9 → 7），摘要与 note 同源统计 |平台能力的**实测结论压过静态推断**（`probe.json` 的 `platform:<符号>`，剪贴板桥"写了代码"不再自动算通过）、**失败项原因进报告**（正文直接写「实测原因：…clipboard-rs…」）、扫描层 `R3-015` 文案同步成最终结论（**不可用 + 需 `READ_PASTEBOARD` + `9568289`**）⇒ **EcoPaste 可用率 100% → 85%（6/7）**，如实暴露"剪贴板历史在鸿蒙三方应用做不了"
- **v0.39.100**：修掉「`.so` 就在盘上却报没产出」的产物闸误报（现在期望产物名优先，note-gen-2 的 ⑤ 构建第一次整条通过）；0.39.104–0.39.105 修 ⑥ 验证屏的分类与折叠：`smoke` 项不再混进移植主行（主行 9 → 7），摘要与 note 同源统计 |0.39.90 补了「后端已停止响应」的自检与提示
- **v0.39.98**：给 ⑦ 迁移报告屏补上同一条回读通道（`t2h:report {action:"load"}`），`ui_report` 可用 `reportLoaded/reportSource` 断言「屏上的数字来自落档」；**0.39.100** 修掉一处让整步功亏一篑的**误报**：`.so` 明明就在盘上（33 MB、刚编出来的），产物闸却报「没产出 `libtauri_app_lib.so`」——cargo 的 artifact 列表里 deps 的 hash 中间产物排在前面，旧实现取「第一个 `.so`」拼出了不存在的路径；现在**期望产物名优先**（`lib<name>.so` 即 HAP 真正加载的那个），note-gen-2 的 ⑤ 构建**第一次整条通过**（`assetDiff.matched=12`，此前一个前端键都没比上）
- **v0.39.95**：修掉环境体检的两处**假缺失**——`hdc` 走了已过期的 `DEVECO_SDK_HOME`、`llvm-mingw` 只认一条写死路径，现在按「真的能跑到」判；0.39.96–0.39.98 让 agent 干完的活**上得了屏**：①②⑤⑥⑦ 五屏进屏按落档回读（纯读盘、不重跑），监管态补第三态「**已交接**」
- **v0.39.95**：修掉环境体检的两处**假缺失**——`hdc` 走了已过期的 `DEVECO_SDK_HOME`、`llvm-mingw` 只认一条写死路径，现在按「真的能跑到」判（复用 `hdcPathOr()`、按 PATH + 版本化目录找 clang），每项标出**影响哪一步**，不适用当前宿主机的项不再展示；0.39.96–0.39.97 让 agent 干完的活**上得了屏**：① 迁移画像 / ② 依赖扫描 / ⑤ 构建 / ⑥ 验证四屏进屏按落档回读（纯读盘、不重跑），监管态补第三态「**已交接**」——agent 自己收尾时不再显示成「进行中」
- **v0.39.94**：新增 `probe`——agent 自己在真机上**点一下再判定**功能可用性（`dumpLayout → 按文本取 bounds 中心 → uiInput click → 再 dump 比对 → 截图 → 写 probe.json`），技能与任务书同步教会它
- **v0.39.92**：打通整条真机链路（`sign --auto` → signed HAP → 装机启动 → verify 100%），并补上「命令做成了却不落档」这处假失败
- **v0.39.91**：修掉三处**工具自身**的误报/漏报：指纹闸只认 `assets/` 布局、`ohpm.bat` 在 Windows 上不能直启、轮次预算只改内存不落文件
- **v0.39.90**：补了「后端已停止响应」的自检与提示

## 💡 为什么是它

把灵渠和「拿一堆散装脚本/技能包 + 让 AI 现场发挥」的路线放在一起比，差异不在单个功能，而在**形态**：

| | 传统「技能包 / 散装 CLI」路线 | **灵渠** |
|---|---|---|
| **感知全景** | 雁过不留痕：技能是静态文档，agent 撞了什么坑、走到哪一步、哪步卡住——散落在会话与日志里，**没有一处能看到移植的全貌** | **8 步流水线全程落档**（`.lingqu/<步骤>/<工程>.json`）：迁移画像（五类清单 + 评分 + C1/C2/C3）、依赖矩阵、改造 diff、构建闸门、真机证据——**每一步都看得见、可断点、可回滚** |
| **生命周期** | 一次会话 = 一次搬运：会话关了，上下文就没了；换个应用、隔两周再回来，从零开始 | **断点续迁 + 任务状态机**：工程停在哪一步、哪些过了哪些没过，落档说了算；随时接着跑 |
| **迁移质量** | 「跑完了」≈「能用了」：退出码 0 就算成功，白屏、旧 .so、假安装都发现不了 | **落档说了算 + 六项门禁 + 真机证据链**：判定字段写进 JSON 才算通过；真机截图 / hilog / dumpLayout 四段判据，报告里「100%」和「尚未验证」不会打架。遇到鸿蒙侧没有的插件 API，任务书写死**三层适配优先于降级**（wry/tao fork 差异层 → 平台条件编译 → API 映射到 ArkWeb/系统能力）——降级是最后手段且必须登记，静默砍功能算移植失败 |
| **知识底座** | agent 靠模型记忆答鸿蒙 API 语义：训练数据旧了就猜错，猜错就白烧一轮交叉编译 | **内置华为开发者知识库**（cjh 1.6.13 起支持 MCP Streamable HTTP 传输，**随包现为 v1.6.29**；`searchDocuments`/`getDocumentsById`）：任务书写死"何时该查、结论带出处"——agent 先检索鸿蒙官方 RAG 再动手，答 API 语义注明来源文档 |
| **经验沉淀** | 技能包靠人写人维护：写完就旧，AI 撞到新坑也无法自行记账；**雁过不留痕** | **AI 自动进化飞轮**：agent 自己写经验（四段式）、机器攒未命中证据、人只做裁决——指纹 / 规则 / 技能**从真实迁移里长出来**，下一个应用自动吃上 |
| **上手成本** | 用户自己装环境、找技能、配 prompt、拼 CLI：工具越好用，前置功课越多 | **开箱即一台完整工作台**：内置 AI 引擎（cjh 随包分发、SHA256 校验、自动拉起），46 个 `t2h:*` 命令 + 25 条 CLI 子命令开箱即用；一条 `migrate` 从源码到真机 |
| **谁来干活** | 人写 prompt 驱动 AI，AI 每一步都要人盯着 | **agent 是执行者，工具是它的手**（ADR D-015）：任务书交出去，AI 自己跑流水线；停滞/超预算才叫人，人工介入逐次记录（验收 A3 ≤5 处的口径） |

一句话：**技能包给 AI 一本攻略书，灵渠给 AI 一条带闸门的流水线和一个会自己写攻略的大脑。**

攻略书会过时，流水线不会——每迁一个应用，流水线上的证据都沉淀进飞轮，这正是
[AI 自动进化飞轮](#-ai-自动进化飞轮本项目的特色)那章所描述的机制。

**追问：为什么不做成命令行或纯 skills 形式？**（命令面我们其实保留了——`lingqu-cli` 25 条
子命令就是给 AI 用的；这里回答的是"给人的形态"为什么是桌面可执行工具）

- **纯 skills 通用但雁过不留痕**：技能是静态文档，迁移走到哪一步、哪步卡住、撞了什么坑，
  全部散在会话与日志里——**感知不到移植的全貌与生命周期**；而且用户要自己挑 agent、装
  环境、找技能、配集成，**碎片化**程度高，知识技能的沉淀复用也基本靠人维护；
- **纯 CLI 对人不够友好**：证据要自己翻 `.lingqu/` 下的落档文件，流水线全景、断点状态、
  风险分级没有一眼可见的地方；
- **桌面可执行工具把这层全包了**：**使用简单、功能全面**——8 屏导航感知全景与生命周期、
  **内置智能体（cjh），开箱配置好密钥即可用**（SHA256 校验 + 自动拉起，无需装运行时）、
  落档即证据、六项门禁、断点续迁、**数据飞轮进化机制内建**；CLI 面仍在（给 AI 与自动化），
  但人面对的是工作台，不是一堆命令。

顺带说明：**skills 本项目也有**——[`skills/t2h-ohos-port/`](skills/t2h-ohos-port/SKILL.md)
（SKILL.md + 11 篇 references）就是给 agent 的移植技能，飞轮回流通道会把它装进 agent 的
技能库；只是 skills 之上还有**可视化工作台、迁移画像、依赖扫描矩阵、六项门禁与数据飞轮**
这些 skills 本身做不到的层——**工具是"skills + 工程 + 可视化 + 飞轮"的整体**，缺哪层
"雁过留痕"都不成立。

---

## 🧩 已验证的迁移样本（上游开源地址）

灵渠不拿玩具工程充数——下面这些都是**真实开源 Tauri 应用**，已经迁到鸿蒙 PC 上装得上、起得来、界面出得来，
每一条都挂可复查的证据（`.lingqu/<步骤>/<工程>.json` 落档 + 真机截图 + 迁移报告）。

| 样本（上游开源地址） | 是什么 | 鸿蒙侧成果 / 迁移方式 | 验证到哪一步 |
|---|---|---|---|
| **[cc-switch](https://github.com/farion1231/cc-switch)** | Claude Code / Codex / Gemini CLI 的 All-in-One 配置管理器（Tauri v2 + React），社区热门项目 | 移植版开源**两份**：[**qq8864/cc-switch-harmonyos**](https://atomgit.com/qq8864/cc-switch-harmonyos)（早期手工桥接路线）与 [**qq8864/cc-switch-ohos-port**](https://atomgit.com/qq8864/cc-switch-ohos-port)（2026-12-15 由灵渠 **8 步流水线**驱动重做，含 `.lingqu/` 各步落档与真机截图）——Rust 交叉编译出 `libcc_switch_lib.so`，ArkWeb 渲染原版 React 前端，**前端零框架改动** | 新仓实测：`build exitCode=0 / errorCount=0`、前端指纹 **109/109**、`hap signed=true`、`deploy installed/started=true` 且**进程常驻、首屏为完整 CC Switch 界面**（`docs/screenshots/` 三张：闪退 / 错误边界 / 正常首屏）；2026-12-17 收口：8 类平台 API 全部补鸿蒙降级、前端事件监听加观测日志 ⇒ `verify` **7/7 pass（100%）**（`platform-api` pass、`events` pass：`session-index-status` / `usage-cache-updated` 真机日志行证据）、`report` 重生成、verify 通过自动 `export` ok=true、`notes` 重跑（候选 0）；作为**追加验证样本**记录 |
| **[note-gen](https://github.com/codexu/note-gen)** | AI 笔记 / 写作工具（Tauri v2 + Next.js），GitHub 热门项目 | 移植版开源：[**qq8864/note-gen-ohos**](https://atomgit.com/qq8864/note-gen-ohos)（含真机截图 `ohos/screenshots/` 与 `.lingqu/` 落档）；灵渠 8 步流水线全流程驱动 | **8 步 8/8**；移植验收 **100%**（0.39.208 复核：`verify 100%（3/3）`，signed HAP **33,611,070 B**、真机 `installed/started/pageLoaded` 全 true；早期 0.39.146 读数 83% 为旧落档）；原应用业务功能 180 条单列冒烟不计入；人工介入 0 处 |
| **[habit-tree](https://atomgit.com/qq8864/habit-tree)** | 习惯养成打卡（Tauri 2 + redb 本地库） | 移植版开源：[**qq8864/habit-tree**（`ohos` 分支）](https://atomgit.com/qq8864/habit-tree/tree/ohos)（仓内 `shots/` 有真机截图） | 8 步 **8/8**；按 A4 新口径（只数移植项）**100%**——移植 5 项：通 4 / 免判 1（4 处平台 API 已全部落地，`open_url` 走 NAPI 桥投 Want）/ 未测 0；真机截图 + hilog 证据齐全；0 处人工介入 |
| **[m3u8dl-tauri](https://atomgit.com/qq8864/m3u8dl-tauri)** | m3u8 视频下载器（Tauri 2 + 子进程编排） | 源码镜像：[**qq8864/m3u8dl-tauri**](https://atomgit.com/qq8864/m3u8dl-tauri)；移植版（含 `.lingqu/` 落档）：[**qq8864/m3u8dl-tauri-ohos**](https://atomgit.com/qq8864/m3u8dl-tauri-ohos) | 8 步 **8/8**、真实 HAP 装机启动；移植验收 **80%**（2026-12-06 本机重跑 verify：移植 5 项，通 4 / 未过 1——那 1 项是「4 处平台限制是否都有落地降级方案」）（「选择文件 / 保存目录」已接 NAPI 桥 + ArkTS `DocumentViewPicker`，桌面侧仍 `rfd::FileDialog`；`temp_dir` 已改为沙箱 `files/tmp`；真机选目录/选文件待下次设备在线复验）；此前「核心功能 40%」含原应用业务功能，不再作为 A4 依据 |
| **[rust-music](https://atomgit.com/qq8864/rust-music)** | 音乐播放器（Rust + Tauri 2，对齐 cj-tauri `examples/music`） | 源码镜像：[**qq8864/rust-music**](https://atomgit.com/qq8864/rust-music)；移植版（含 `.lingqu/` 8 步落档与真机截图）：[**qq8864/rust-music-ohos**](https://atomgit.com/qq8864/rust-music-ohos) | 8 步 **8/8**、真机起得来；按 A4 新口径（0.39.208 复核）**100%**（移植项通 3 / 共 3；早期 0.39.106 统计 80% 为旧落档）。0.39.106 修掉扫描器「只认 `src-tauri/`」导致该扁平布局工程清单恒为 0、分母缩成 3 项偏高成 100% 的误判 |
| **[juCang / 聚藏](https://atomgit.com/qq8864/juCang)** | 收藏聚合阅读器（Tauri 2 + React 19，本地优先） | 源码镜像：[**qq8864/juCang**](https://atomgit.com/qq8864/juCang)；**移植版未单独开源**（未建 `*-ohos` 仓，读数取自当时落档） | 装配链打通（HAP 34 MB 出包、真机启动）；旧口径 **85%**，`events` 项待真机实测 |
| **[EcoPaste](https://github.com/EcoPasteHub/EcoPaste)** | 跨平台剪贴板管理工具（Tauri 2 + Vue，7.6k★） | 移植版开源：[**qq8864/ecopaste-ohos**](https://atomgit.com/qq8864/ecopaste-ohos)（含真机截图与 `.lingqu/` 落档）；**`sign --auto` 正式自签**（`auto_debug_…`，profile 含本机 UDID）→ `libeco_paste_lib.so` 交叉编译 → HAP 装配 → 真机装机启动 | **8 步 8/8**、真机进程常驻 + 前台是本应用、onboarding 6/6 → 主界面正常渲染；移植验收 **85%**（移植项 7：通 6 / 未过 1）——那 1 项是 `platform-api`：**剪贴板在鸿蒙三方应用不可用**（`getDataSync()` 返回 `records=0`，声明 `READ_PASTEBOARD` 则设备拒装 `9568289`），属平台限制、报告如实计为未通过；业务功能（剪贴板历史）不在移植分母，风险段单独写明 |

> **口径说明**：通过率只数**移植验收项**（装得上 / 起得来 / 渲染得出 / 前端资源进包 / IPC 与事件通道 / 平台能力有落地等价物）；
> 原应用自己的业务功能只作冒烟记录、**不判失败**——理由见 [`docs/设计决策记录.md`](docs/设计决策记录.md) ADR **D-020**，
> 逐项状态见 [`docs/需求追踪.md`](docs/需求追踪.md)。

### 🏷 移植版仓库（工程源码 + 真机截图 + `.lingqu/` 落档）

迁移成功的工程都不止留在本机工作区——**单独建了仓**，仓里 README 写明工程路径、改动清单、
构建/签名/部署步骤与验收读数，`docs/ohos/` 有真机截图，**`.lingqu/` 迁移落档也随仓提交**
（各步判定 JSON + 取证截图），拿到仓就能对着落档复核"哪一步验到哪"。

| 样本 | 移植版仓库 | 验收读数 | 仓内真机截图 |
|---|---|---|---|
| **DBX** | [**qq8864/dbx-ohos**](https://atomgit.com/qq8864/dbx-ohos) | 移植验收 **83%** · signed HAP **99.6 MB** · 8 步 **8/8** | 新建连接 / 插件中心 / 系统文件选择（Picker 端到端回填沙箱路径） |
| **EcoPaste** | [**qq8864/ecopaste-ohos**](https://atomgit.com/qq8864/ecopaste-ohos) | 移植验收 **85%**（`platform-api` 登记 platform limit）· signed HAP **21.7 MB** | onboarding 首页 / 「Open」走 Want 打开系统浏览器 |
| **N_m3u8DL-Tauri** | [**qq8864/m3u8dl-tauri-ohos**](https://atomgit.com/qq8864/m3u8dl-tauri-ohos) | 移植验收 **80%**（2026-12-06 重跑：移植 5 项，通 4 / 未过 1）· signed HAP **8,257,155 B** · 8 步 **8/8** · 真机装机启动 | 「选择文件 / 保存目录」已接 ArkTS `DocumentViewPicker`；真机截图见移植版仓 |
| **habit-tree** | [**qq8864/habit-tree · `ohos` 分支**](https://atomgit.com/qq8864/habit-tree/tree/ohos) | 移植验收 **100%**（移植 5 项：通 4 / 免判 1）· 8 步 **8/8** · 人工介入 **0** 处 | `shots/`：详情 / 网格 / 首页（鼓）三张 + 庆祝动画两段截图；**`.lingqu/` 落档当时未纳入本仓**（要复核请在本机跑一遍 `lingqu-cli verify`） |
| **rust-music** | [**qq8864/rust-music-ohos**](https://atomgit.com/qq8864/rust-music-ohos) | 移植验收 **100%**（0.39.208 复核）· 8 步 **8/8** · 真机起得来 | `.lingqu/evidence/`：真机两张截图；`.lingqu/` 8 步落档（scan/deps/port/build/hap/sign/deploy/verify/report）+ `export/` 清单随仓；`gen/ohos` 未入仓（`.gitignore` 里的 `/gen`），要复现 HAP 请用迁移台重新生成 |
| **note-gen** | [**qq8864/note-gen-ohos**](https://atomgit.com/qq8864/note-gen-ohos) | 移植验收 **100%**（0.39.208 复核：verify 3/3）· signed HAP **33.6 MB** · 8 步 **8/8** | `ohos/screenshots/`：首页 / 新建笔记 / 新建画布（真机探针取证，含 `dumpLayout` 前后对比）· `.lingqu/` 落档随仓提交 |
| **墨记 MarkNote** | [**qq8864/mark_note**](https://atomgit.com/qq8864/mark_note) | R-2 压测样本：`deps` 497 条（判 13 不可用 / 9 需 patch） | — |
| **cc-switch** | [**qq8864/cc-switch-harmonyos**](https://atomgit.com/qq8864/cc-switch-harmonyos)（早期手工桥接）+ [**qq8864/cc-switch-ohos-port**](https://atomgit.com/qq8864/cc-switch-ohos-port)（8 步流水线重做） | 新仓：`build` **0 错** · 前端指纹 **109/109** · `hap` signed · 真机 **首屏正常渲染**（进程常驻）；**0.39.236 收口：`verify` 7/7 pass（100%）**（`platform-api` pass、`events` pass：`session-index-status` / `usage-cache-updated` 真机日志证据）、`report` 重生成、自动 `export` ok=true | `docs/screenshots/`：闪退 / 错误边界 / 正常首屏 三张 · `.lingqu/` 各步落档 + `.lingqu/verify/cc-switch.probe.json` 随仓 · `src-tauri/gen/ohos` 源码入仓（`entry/build` 与 `oh_modules` 已 gitignore） |

> 口径：**仓里写什么就是验到什么**——没截到图就不写"已适配"（m3u8dl 那条即如此）；
> 各仓 README 顶部都标了「本项目由[灵渠迁移台](https://atomgit.com/qq8864/lingqu)移植」并给回链。

### 📋 样本台账（测过的都记在这，含只做静态评测与排队待测的）

上表是**已上真机验证**的 7 个；这张是**全部测过的样本**（含只做了静态评测、正在压测的）与**排队待测**。
「测到哪一步」一律按落档（`.lingqu/<步骤>/<工程>.json`）如实标注——**静态评测 ≠ 迁得动**，别把两列看串。

| 样本 | 上游开源地址 | 测到哪一步 | 备注 |
|---|---|---|---|
| cc-switch | [farion1231/cc-switch](https://github.com/farion1231/cc-switch)（移植版：[cc-switch-harmonyos](https://atomgit.com/qq8864/cc-switch-harmonyos) + [cc-switch-ohos-port](https://atomgit.com/qq8864/cc-switch-ohos-port)） | 8 步 **8/8**；移植验收 **100%**（`verify` 7/7 pass，platform-api / events 均 pass） | 早期 cc-switch-harmonyos 手工桥接；cc-switch-ohos-port 走 8 步流水线并在 0.39.236 收口 |
| note-gen | [codexu/note-gen](https://github.com/codexu/note-gen)（移植版：[note-gen-ohos](https://atomgit.com/qq8864/note-gen-ohos)） | 8 步 **8/8**；移植验收 **100%**（0.39.208 复核） | 业务功能 180 条单列冒烟；人工介入 0 处 |
| habit-tree | [qq8864/habit-tree](https://atomgit.com/qq8864/habit-tree)（移植版：[habit-tree · `ohos` 分支](https://atomgit.com/qq8864/habit-tree/tree/ohos)） | 8 步 **8/8**；移植验收 **100%** | 0 处人工介入 |
| m3u8dl-tauri | [qq8864/m3u8dl-tauri](https://atomgit.com/qq8864/m3u8dl-tauri)（移植版：[m3u8dl-tauri-ohos](https://atomgit.com/qq8864/m3u8dl-tauri-ohos)） | 8 步 **8/8**；移植验收 **80%**（2026-12-06 重跑：通 4 / 未过 1） | 原生选择框已接 ArkTS `DocumentViewPicker` |
| rust-music | [qq8864/rust-music](https://atomgit.com/qq8864/rust-music)（移植版：[rust-music-ohos](https://atomgit.com/qq8864/rust-music-ohos)） | 8 步 **8/8**；移植验收 **100%**（0.39.208 复核） | 扁平布局；移植版仓含 `.lingqu/` 8 步落档 + 真机截图 + 导出清单；`rust-music-3` 源码已不在本机，以 0.39.208 复核落档为准 |
| juCang / 聚藏 | [qq8864/juCang](https://atomgit.com/qq8864/juCang) | HAP 出包 + 真机启动；旧口径 85% | `events` 项待真机实测；**移植版未单独开源**（读数取自当时落档，未建 `*-ohos` 仓） |
| mark_note | [qq8864/mark_note](https://atomgit.com/qq8864/mark_note) | **R-2 压测已出结果**：`deps` 497 条（判 13 不可用 / 9 需 patch）；`build` exit 101——唯一 crate 级失败点 `libdbus-sys`（矩阵原判"可用"⇒ **FN**，已回填 `R2-DEPS-013`） | 墨记 MarkNote（Tauri v2 + Rust `satteri` + React 19）；`src-tauri` 布局 |
| tauri-mqtt-client-ohos | [OpenHarmonyPCDeveloper/ohos_mqtt_client_tauri](https://atomgit.com/OpenHarmonyPCDeveloper/ohos_mqtt_client_tauri) | **R-2 压测已出结果**：`deps` 555 条（判 10 不可用 / 7 需 patch）；补齐 target CC 与修掉过期 SDK 路径后 **`build` `exit=0 / errors=0` 真的编过**（"不可用"预测一条都没被触发，待查是过度预测还是被 cfg 排除） | 网络长连接 + fork 依赖形态 |
| EcoPaste | [EcoPasteHub/EcoPaste](https://github.com/EcoPasteHub/EcoPaste)（移植版：[ecopaste-ohos](https://atomgit.com/qq8864/ecopaste-ohos)） | **真机跑通（正式自签版）**：`sign --auto` 出含本机 UDID 的 profile（包名 `com.ayangweb.eco_paste`）→ `hap` `signed=true` → `install`/`start` 成功 → **onboarding 从 1/6 走到 6/6、主界面列表渲染出空态**；`verify` 出 stats（移植项 7、covered 6） | 跨平台剪贴板管理工具（Rust + Tauri，7.6k★）；移植中修掉 5 处桌面专属 builder 方法 + 2 个启动期致命坑（`tauri-plugin-log` 的 `LogDir` EPERM、路径 API 返回不可写路径） |
| dbx | [t8y2/dbx](https://github.com/t8y2/dbx)（移植版：[dbx-ohos](https://atomgit.com/qq8864/dbx-ohos)） | ✅ **真机跑通、界面可见**：交叉编译 `exit=0`（`libdbx_lib.so` 97 MB）· signed HAP 99,584,663 B · `deploy` 装+启成功 · **进程 + `:render` 进程存活、`#FOREGROUND`、截图为 DBX 真实「新建连接」界面**（getVer 两轮修复：数据目录 EPERM、重复 `main` webview、黑屏的 `defaultPage`×label 组合）· 移植验收 **83%**（5/6 有结论；`events` 用 `:memory:` 连接触发存活事件实测转正；`platform-api` 仍有 10 处未落地降级）· 报告 **8 步 8/8** | 轻量跨平台数据库客户端（Rust + Tauri + Vue，100+ 数据库，30.9k★；27 crate workspace） |
| HuLa | [HuLaSpark/HuLa](https://github.com/HuLaSpark/HuLa)（移植版：[**hula-ohos**](https://atomgit.com/qq8864/hula-ohos)） | 🟡 **真机跑到登录页**（2026-12-04 首次上真机）：交叉编译 `exit=0`（前端指纹闸 `matched=447 / stale=0 / missing=0`）· signed HAP **44,059,049 B** · AGC 自动签名 · `deploy` 装+启成功（**pid 65075 → 6209**，主进程与 `:render` 都在、`#FOREGROUND`）· **登录页完整渲染**（`uitest dumpLayout` 读到 `邮箱/HuLa账号`、`输入 HuLa 密码`、`第三方登录/注册`、`扫码登录`）· 移植验收 **5/6 = 83%** · 报告 **8 步 8/8** · 人工介入 0 | 跨平台即时通讯桌面应用（Rust + Vue3 + Tauri，7.8k★；多窗口 / 托盘 / 全局快捷键 / 音视频，原生能力位最全的一个）。**托盘优先**工程（原始 `app.windows` 为空数组）⇒ 鸿蒙无托盘，首窗改落 `/login`；`platform-api` 三处未落地：`app_config_dir`、`tauri-plugin-opener`、`tauri-plugin-clipboard-manager`；**登录后的 `home` 窗口（鸿蒙多窗口）仍未打通**——只证明"能编译/装/启/渲染"，见移植版 README 的已知限制 |

> 台账口径：**只登记真的跑过命令的样本**，跑失败也照写（环境拦、工具链缺、样本自身坏都算结果）。
> 新样本进队时先补 `scan` + `deps`（纯静态、可复跑），再决定是否进 8 步流水线。

---

## 🚀 AI 自动进化飞轮（本项目的特色）

迁移工具的通病是**每次迁移都从零开始**：这次的报错、这次的绕法，写在会话里、日志里、人的脑子里，
下一个应用再来一遍。灵渠把它做成一个**闭环**：干活的 agent 自己写经验，机器攒证据，人只做裁决。

![AI 自动进化飞轮](docs/imgs/flywheel.png)

**每一次迁移的经验都自动沉淀**——不用人催、不用人记：agent 在迁移途中把学到的写进
`<工程>/.lingqu/notes/<工程>.md`，未命中的报错自动进台账，攒够次数进入候选池。下图是实拍：
rust-music 迁移中，右侧 AI 助手面板正在落笔经验（`hashline_edit` 写 `notes/rust-music.md`），
中栏是同轮迁移八步全绿的现场：

![飞轮实拍：迁移经验自动沉淀](docs/imgs/flywheel_shortcut.png)

**关键设计（为什么不是"让 AI 自己改技能库"）**

| 决策 | 理由 |
|---|---|
| 认知层**不许全自动写** | 指纹与规则会**直接指挥 agent 改用户工程**（动 `Cargo.toml` / `lib.rs` / `hvigorfile.ts`）——人复核一条规则 5 分钟，一条错规则毁掉一个样本的可信度 |
| **不热替换**本地 `skills/` | 技能正文进 **system prompt**，热替换 = prompt 漂移：行为变了却没人知道为什么 |
| 只记**验证过**的事 | 四段里的「修法」必须是实际生效的那个；空标题直接拒绝写盘 |
| 次数 = 可信度代理 | 1 次可能是命令写错，≥2/≥3 次基本就是系统的脾性 |
| 内容走**文件**不走参数 | 仓颉程序在 Windows 上接不了非 ASCII 的 `argv`（`AGENTS.md` §4-119）→ `--body <json>` |

**它是否真在转，看这四个数**：`notes` 条数（↑ 说明 agent 在记）· 同签名未命中次数（补完指纹后应停止增长）·
指纹/规则条数（缓慢 ↑，只收通用的）· 人工介入 A3 与可用率 A4。

> **不登录、不想贡献，飞轮照样转**：经验/台账/候选池全部落在本机 `.lingqu/` 下，裁决入库的
> 默认去处是**用户级认知层** `~/.lingqu/flywheel/`（指纹/规则/技能，离线可用，`t2h:skill`
> 装回 agent）；向公共技能仓提 PR 是**可选的分享**，不是沉淀的前提（演进路线见
> [`docs/AI自进化飞轮.md`](docs/AI自进化飞轮.md) §8 阶段 4）。

> 完整技术文档（五层结构、七个环节的接口与判据、数据结构、度量、纪律与反例、已知边界、演进路线）：
> **[`docs/AI自进化飞轮.md`](docs/AI自进化飞轮.md)**；
> 入库标准与格式（三条件 + 三追问、四段 → `pitfalls.md` 三段 的映射与示例、反例、PR 清单）：
> **[`docs/经验入库规则.md`](docs/经验入库规则.md)**

---

## 📸 截图

> **🖥 想先点一下看看？** [**在线预览界面（GitHub Pages）**](https://yangyongzhen.github.io/lingqu/) ——
> 8 屏工作台的**可交互静态页**（`docs/ui-mockup.html` 原样发布，单文件、零外部依赖，手机也能看）。
> ⚠️ 那一页是**版面与交互示意**（示例数据），不是某次真实运行的结果；
> 真实数字看下面的真机截图与 `docs/进度记录.md` 里的落档读数。
> 💡 **网页 ≠ 本项目的形态**：灵渠是**桌面应用**（cj-tauri 仓颉外壳）——**内嵌智能体、开箱即用**：
> 交付物是**单个可执行文件**（AI 引擎随包、双击可运行，无需安装依赖），唯一要配的是**模型 API Key**；
> 网页只是把界面做成了静态演示页。
> 维护：改完 `docs/ui-mockup.html` 后跑 `./scripts/publish-demo.sh` 重新发布

**① 工作台（真实窗口，1280×840）** — 左栏 8 屏导航与六项徽标、中栏当前步骤、右栏 AI 面板；
顶栏是当前工程，AI 引擎状态在页脚（`WS 已连接 / 引擎 running`）。

![工作台](docs/imgs/workbench.png)

**⑦ 迁移报告屏（真实落档生成）** — 结论一行（8 步 8/8、可用率 85%、人工介入 1 处）、**风险分级**（高 0 / 中 3 / 低 3，共 6 条）、
三段式正文（做了什么 / 没做什么 / 需要你做什么）与「迁移矩阵」。

![迁移报告](docs/imgs/report.png)

**真机侧（鸿蒙 PC，HAD-W32 / HarmonyOS 7.0.0.111 / API 26）** — Rust+ArkWeb 混合应用在真机上的运行画面：

![鸿蒙真机上的 Rust+ArkWeb 应用](docs/imgs/ohos-music-screenshot.jpg)

### 八屏全流程（真实窗口 · 1936×1048 · 逐屏 `PrintWindow` 抓取）

`LINGQU_UI_PROBE=shots` 让页面自己按左栏顺序走一遍 8 屏，抓图侧监听 `activeScreen` 变化、逐屏抓真实窗口；
**每个数字都由 `.lingqu/` 落档回投**（断点板、扫描、构建、验证、报告读数一致），不是示例值。

| ① 一键迁移 | ② 项目 / 环境 |
|---|---|
| ![一键迁移](docs/imgs/ui-01-migrate.png)<br>cjh 是执行者：这里给的是任务书与九步进度断言 | ![项目与环境](docs/imgs/ui-02-env.png)<br>体检 8 项全就绪、最近项目带落档评分、工具箱路径逐个可查 |
| **③ 迁移画像** | **④ 依赖扫描** |
| ![迁移画像](docs/imgs/ui-03-profile.png)<br>可迁移度 95（runtime.api）、识别项 R=13、清单按迁移单元计 | ![依赖扫描](docs/imgs/ui-04-deps.png)<br>540 个包、需 patch 0、不可用 11 |
| **⑤ 规则改造** | **⑥ 构建打包** |
| ![规则改造](docs/imgs/ui-05-port.png)<br>确定性改造 0 处，每处都给依据与回滚单元 | ![构建打包](docs/imgs/ui-06-build.png)<br>交叉编译 / HAP 装配 / 签名三条闸，3/3 |
| **⑦ 真机验证** | **⑧ 迁移报告** |
| ![真机验证](docs/imgs/ui-07-verify.png)<br>可用率 100%（通过 3/3，平台限制与未验证各占位） | ![迁移报告](docs/imgs/ui-08-report.png)<br>8 步 8/8、人工介入 0 处、风险分级 5 条 |

> 截图口径：前两张是**真实应用窗口**（`CopyFromScreen` 抓取本应用窗口区域，非示意图）；
> 报告屏那一张是用 `LINGQU_UI_PROBE=risk` 触发一次真实的 `t2h:report` 后截的（报告内容 100% 来自落档）。
> 第三张是迁移样本 [`rust-music`](https://atomgit.com/qq8864/rust-music)（Rust + Tauri 2）
> **真实移植成功后在鸿蒙 PC 真机上的运行画面**。
> **界面里没有示意数据**——所有数字都绑定真实落档（§4-94/§4-95）。

---

## 📋 能力矩阵

| 能力 | 状态 | 证据 |
|---|---|---|
| **8 步迁移流水线**：扫描 → 依赖矩阵 → 规则改造 → 交叉编译 → HAP 装配 → 签名 → 真机部署 → 真机验证（+ 报告 / 断点续迁 / 批量矩阵） | ✅ 全部落地 | `t2h:scan/deps/port/build/hap/sign/deploy/verify/report/resume/batch` |
| **规则改造**（确定性，幂等可回滚） | ✅ 33 条规则 | `R2-PORT-001…033`（含 0.39.53 的 015：自动注掉 hvigorfile 的 tauri 钩子，修 `00308018`；0.39.99 的 016：`reqwest` 关 `default-tls` 改 rustls，修 `Could not find directory of OpenSSL`；0.39.114 的 017：桥两侧检测——Rust `call_arkts("x")` 与 ArkTS `case "x"` **只报不写**，命名要判断，不替人改；0.39.187 的 020：桌面专属段 `not(any(android,ios))` 收窄掉 OHOS——`screenshots→libwayshot→nix 0.26` 在 OHOS 上必炸；0.39.190 的 021：注掉 `EntryAbility` 里 `super` 之前的 `getUIContext()`——它在 webview 模式抛异常、async 里被吞 ⇒ `super` 执行不到 ⇒ `loadContent` 不调用 ⇒ **整窗黑屏且不崩、无日志**；0.39.211 的 028：`reqwest` 的 TLS 后端换 rustls——`reqwest_dav` 的 `default = ["reqwest/default"]` ⇒ `native-tls ⇒ openssl-sys`，交叉编译必报 `Could not find directory of OpenSSL`（换后端、不摘 WebDAV）；0.39.191 的 022/023/024 是**鸿蒙启动期三连环**：`tauri_plugin_http` init 返回 EPERM ⇒ 只在桌面注册、日志 `TargetKind::LogDir` 在鸿蒙不可写 ⇒ 改沙箱 `Folder`、配置走 `resource_dir()` 返回 `resource not find` ⇒ 并入内嵌 yaml 分支——三条都按"只改认得出的形状"落地，认不出就跳过并说明；0.39.221 的 029：`app.windows` 为空就补一条窗口——鸿蒙靠配置窗口驱动页面加载，空数组 = 真机**纯黑**且 `load_url` 一次都不被调用；0.39.222 的 030：窗口在、但缺 `url` ⇒ 真机**白页**（`OnPageEnd=1`、截图纯白）——**只报不写**，url 属应用专属，照成功移植仓决定；0.39.227 的 031：应用**源码**里的 Linux 专属门控（`cfg(target_os = "linux")` / `cfg(unix)` / 无门控的 `mod`）没排鸿蒙——鸿蒙的 `target_os` 也是 `linux`，于是拉进 gtk / webkit2gtk / `tauri::tray` 一族，cc-switch 实测 77 个错误里 23 个 `gtk`；**只报不写**，点名到 `文件:行`；0.39.228 的 032/033：桌面 API（`tauri_plugin_dialog` / `tauri::tray` / `tray_by_id` / `.dialog()` / `maximizable`…）的**调用点**没门控、以及"定义被门控调用点还在"（cc-switch 实测 25 个错误里 22 个属这两族）） |
| **错误指纹库**（命中不调模型） | ✅ 30 条 | `FP-001…FP-032`（**008/009 是空位，从未存在**，不补编以保留编号可追溯性；027/028/029 是鸿蒙启动三连环：`http` 插件 EPERM、`log` 的 `LogDir` 不可写、配置走 `resource_dir`；030/031 是"桌面分支被收窄后引用点没跟着门控"：`keyring` 不在鸿蒙图里仍被裸调、`#[command]` 全平台分支都被 cfg 掉而 `use`/注册点还在；032 = 签名材料口令解不开 `11014003`），`t2h:diagnose` 命中即给修法 |
| **HAP 装配 + 闸门** | ✅ 真机 15 MB 级产物 | 点名校验 `lib<module>.so`、前端指纹闸（`.so` 内嵌 AssetKey ↔ `dist/`） |
| **HAP 包自签名（路线 A：AGC 云生成 + 本地签名链）** | ✅ 真机打通，**全程摆脱 DevEco Studio** | **纯仓颉 AES-128-GCM 解密签名口令 + hap-sign-tool 本地签名链**（`compiler/sign_*.cj`），`sign --auto` 一条命令 → `signed=true` + `install bundle successfully`——签名两态自动判定（debug/release）+ 上架前强提醒 |
| **真机部署与验证** | ✅ 3 个样本 | `hdc install` / `aa start` / `hilog` / `uitest dumpLayout` 四段判据；A4 新口径可用率（只数移植项）habit-tree **100%** · m3u8dl **100%** · rust-music-3 **80%**（note-gen-2 83%；juCang 85% 旧口径待重算） |
| **AI 一体化**：一键迁移（后台 8 步）+ **把任务书交给 cjh 让它自己干** | ✅ 实机跑过 | `t2h:migrate` / `t2h:autoport_*`；juCang 一轮 AI 自动迁移 8/8 |
| **报告**：三段式 + 风险分级 + 自动出报告 | ✅ | `t2h:report`；AI 路径跑完自动出报告（0.39.54） |
| **AI 自动进化飞轮**：经验落盘 + 未命中台账 + **候选池（suggest/archive）** → 认知层 | ✅ 实现（agent 侧实跑观察中） | `t2h:notes` / `t2h:diagnose` + `notes_test` 24 例；阶段 1 已端到端实测（候选门槛三层生效、入库后出池）；**未验**：agent 在真实迁移途中是否照做 |
| **A4 能力位矩阵**（20 项 × Windows 现状 / 鸿蒙实测 / 处置） | ✅ 20 项全测完：`app` **16**、`limit` **4**、`unknown` 0 ⇒ **可用率 80%** | `t2h:capability` + `lingqu-cli capability`；清单唯一真相点是 `src/capability.cj` 的 `capabilityCatalog()`，逐样本落档 `.lingqu/capability/<工程>.json`；明细见 [`docs/A4能力位矩阵.md`](docs/A4能力位矩阵.md) |
| 5 样本矩阵（D-020 口径，只数移植验收项） | ✅ **5/5 已验证，均值 89.6%**（追加样本 cc-switch **100%**） | `t2h:batch` 一屏出数；逐样本读数见 [`docs/A4复核-5样本.md`](docs/A4复核-5样本.md) 与 [`docs/需求追踪.md`](docs/需求追踪.md)（dbx 83% · EcoPaste 85% · rust-music 100% · m3u8dl-tauri 80% · note-gen 100%，五样本 `hap/deploy/verify/report` 四份落档全齐）；追加验证样本 cc-switch：`verify` 7/7 pass（100%，platform-api / events 均 pass）；同轮 `batch` 读数：人工介入 **8 处（1.6 处/应用）≤5 ✅** |

---

## ⚡ 快速开始

**前置**：仓颉 SDK 1.2.1（`cjpm` / `cjc`）、[cj-tauri 框架仓](https://atomgit.com/qq8864/cj-tauri)
（含 `native/libcjtbridge.dll` 与 `native/webview2/WebView2Loader.dll`）、stdx。
详细环境变量表见 [`docs/开发环境.md`](docs/开发环境.md)。

```bash
git clone https://atomgit.com/qq8864/lingqu.git && cd lingqu

./scripts/setup.sh              # 环境体检（只校验，不改任何文件）
./scripts/test.sh -s            # 六项门禁（首次会派生 targets/ 骨架）
./scripts/run-dev.sh -b         # 编译 + 起窗口（AI 引擎自动拉起；需要模型 Key）
```

Windows 用 `scripts\test.bat -s` / `scripts\run-dev.bat`（参数相同）。
**脚本一律 bash 为准，`.bat` 只做「找 bash 再委托」**——一份实现、两个平台（ADR D-012）。

给 AI 引擎配模型（也可以在工作台「设置」里点，写的是 cjh 自己的配置）：

```bash
export DEEPSEEK_API_KEY=sk-xxx      # 或 OPENAI_API_KEY / DASHSCOPE_API_KEY / CJH_API_KEY
```

### 迁一个应用（最小路径）

```bash
lingqu-cli scan   --path <工程>            # 五类清单 + 评分 + 覆盖率（C1/C2/C3）
lingqu-cli deps   --path <工程>            # Cargo 依赖 → OHOS 兼容矩阵 + 替代建议
lingqu-cli port   --path <工程>            # 33 条规则改造（幂等 / 可回滚 / 决策可审计）
lingqu-cli build  --path <工程>            # 交叉编译 + .so 前端指纹闸
lingqu-cli hap    --path <工程>            # HAP 装配（点名校验 lib<module>.so）
lingqu-cli sign   --auto --path <工程>     # AGC 自动签名（唯一人工介入：浏览器授权一次）
lingqu-cli deploy --path <工程> --start    # hdc 装机 + 拉起 + hilog
lingqu-cli verify --path <工程>            # 功能清单 → 可用率
lingqu-cli report --path <工程>            # 三段式报告 + 风险分级

# 或者：一条命令跑完 8 步（卡住时留给 AI 接着干）
lingqu-cli migrate --path <工程> --wait
```

**落档说了算**：`.lingqu/<步骤>/<工程>.json` 写着通过才算通过。
GUI 里对应的入口是「🤖 开始 AI 自动迁移」（`t2h:autoport_start`：准备现场 → 交任务书 → 盯落档 → 停滞/预算时叫人）。

### 打包分发

```bash
bash packaging/pack-win-single-full.sh   # 真·单文件：产物只有一个 main.exe（cjh 与 WebView2Loader 变 PE 资源，运行期释放）
bash packaging/package-win.sh            # 常规目录包（DLL 按导入闭包自动收，漏一个就启动即退 0xC0000135）
```

---

## 🧪 测试与质量

**一句话**：`./scripts/test.sh` 是**唯一交付凭证**——六项全绿才算能交付，而且每一项都要求"看得到明细"。

```
[0] cj-tauri sync         清单 → 派生 targets/（改了 cj-tauri.toml 才需要 -s）
[1] 业务包 cjpm build      零警告（unused / deprecated 一律清零，禁止"先交付后清理"）
[2] 业务包 cjpm test       843 例 / 78 个 *_test.cj，FAILED=0 且 ERROR=0
[3] cj-tauri check        清单校验 + 骨架漂移 + 能力三方比对（声明 × 插件自述 × 实际装配）
[3b] 页面脚本语法          抽出 index.html 的 <script> 块逐个 node --check
[4] targets/desktop build  骨架侧也要编得过且零警告
[5] cli build             AI 用的命令行入口也要编得过且零警告
```

| 质量手段 | 具体做法 | 真实产出 |
|---|---|---|
| **测试只测纯函数** | 进程 / 网络 / WebView2 / 真机部署**不在单测里给出与实机不符的结论**，这类以实机为准 | 843 例覆盖扫描器、依赖解析、规则改造、HAP 闸、签名判定、风险分级、扫描口径、真机探针… |
| **bug 先红后绿** | 修 bug 必须先写复现用例（红）再修（绿） | 本轮 0.39.55 的 3 个真 bug 就是单测当场抓出来的（见下） |
| **零警告是硬判据** | 门禁统计 `warning:` 行数并**打印明细**（只报条数等于没检查） | 0.39.0 曾因"删调用方留下 unused"栽过，之后写进规矩 |
| **界面可自动断言** | `t2h:ui_report` 回投版面指标（grid 列宽 / 当前屏 / JS 错误数 / 面板状态 / 200+ 字段）落 `.lingqu/ui-report.{json,log}` | 没有视觉也能证明版面对；本轮两个截图也是这么验的（像素体检：239/300 种颜色，非空白） |
| **落档即证据** | 每步判定写 `<工程>/.lingqu/<步骤>/<工程>.json`，失败要把闸门第一条 `failures` 贴出来 | 报告、风险分级、断点板、矩阵全部只读落档，不猜 |
| **真机口径不靠退出码** | `hdc` 失败也返回 0 → 只按输出文本判（`install bundle successfully` / `start ability successfully`）；界面是否真画出来用 `uitest dumpLayout` 断言 | 白屏、锁屏、异签名装机这些历史坑都是这么定位的 |
| **踩坑清单** | `docs/踩坑清单.md` **304 条**（原 `AGENTS.md` §4，**按需查**、不进提示词），每条写"现象 → 根因 → 正确做法"，并要求同批进文档 | 近几轮新增 §4-274~295（权限搬运的窗口作用域 / 移出后的幂等判据 / `firstError` 取带码那条 / `tauri.conf.json` 编译期嵌入 / git 依赖只按 rev 记指纹 / 白页=窗口无 url）、§4-300/301（可写路径 / ArkWeb DOM storage）与 §4-302~304（cfg 判定假绿/误报 / 路径 API marker 同源 / probe 事件模式假绿） |

**单测当场抓出的真 bug（0.39.55，都能过编译、跑起来必错）**

| # | 现象 | 根因 |
|---|---|---|
| 1 | 中文标题一进"经验合并"就崩 | 逐字节 `String.fromUtf8([b])`——单个字节不是合法 UTF-8（§4-116，与 §4-113 同族） |
| 2 | 经验里的 `工程` 字段变成 `juCang　时间：…` | 多字段行没在全角空格 `　` 处截断（§4-118） |
| 3 | 未命中台账的累计次数**永远是 1** | `JsonObject.toJsonString()` 是**美化输出**（一条记录 4 行、冒号带空格）→「一条一行 + 按行计数」不成立（§4-117） |

**为什么没有云端 CI**：编译链依赖仓颉 SDK 1.2.1 + stdx + cj-tauri 框架 + DevEco/OHOS NDK（真机步骤还要设备），
公开 CI runner 装不全这些；所以门禁**内置在仓里**（`scripts/test.sh`，跨平台 bash + `.bat` 委托），
本地一条命令复现，任何人 clone 下来跑同一份逻辑。真机步骤以落档与证据图为准，并在
[`docs/进度记录.md`](docs/进度记录.md) 写清「验证到什么程度」。

---

## 🏗 架构

**三层技术栈，一份业务代码两端产物**

| 层 | 用什么 | 说明 |
|---|---|---|
| 外壳 / UI | **cj-tauri**（仓颉 + 系统 WebView） | 窗口、IPC、资产、能力清单、打包；桌面 = WebView2，鸿蒙 = ArkWeb |
| AI 引擎 | **cjh**（仓颉 Coding Agent Harness，进程外 web 模式） | 规划 / 诊断 / 改码，走 `127.0.0.1:8765` 的 REST + WS |
| 迁移引擎 | **仓颉** + 外部工具编排 | 扫描 / 规则改造 / 交叉编译（cargo）/ HAP（hvigor）/ 部署（hdc）/ 证据采集 |

```
lingqu/
├── cj-tauri.toml            # 应用清单——单一真相（id / 窗口 / 资产 / 能力目录）；sync 派生 targets/
├── cjpm.toml                # 业务包（static 库；骨架以 path 依赖引用）
├── src/                     # 业务代码（仓颉）
│   ├── main.cj              # build(): AppSpec —— 命令注册 / 生命周期接线（46 条 t2h:*）
│   ├── notes.cj             # ★ 本地经验（AI 飞轮的经验层）
│   ├── diagnose_miss.cj     # ★ 未命中指纹台账（AI 飞轮的证据层）
│   ├── autoport.cj          # 把任务书交给 cjh；agent 轨迹观测 / 停滞判定 / 轮次预算
│   ├── migrate.cj / resume.cj / batch*.cj      # 一键迁移 / 断点续迁 / 5 样本矩阵
│   ├── port/                # 规则库（R2-PORT-*）+ 错误指纹 + 回滚表
│   ├── compiler/            # 交叉编译 / HAP / 部署 / 签名（含纯仓颉 AES-128-GCM）
│   ├── report/ report_feed.cj                  # 三段式报告 + 风险分级
│   ├── skill_install.cj     # 把技能装进 cjh（飞轮回流通道）
│   └── tests/               # 78 个 *_test.cj（843 例，纯函数口径）
├── cli/                     # lingqu-cli：给 AI agent 用的命令行入口（25 条子命令，--json 输出）
├── assets/ui/index.html     # 工作台前端（原生 HTML/CSS/JS，8 屏 + 右栏 AI 面板，无构建步骤）
├── assets/capabilities/     # 能力白名单（命令 / 事件 / 权限集）
├── skills/t2h-ohos-port/    # 给 cjh 的移植技能（SKILL.md + 11 篇 references）
├── vendor/cjh/              # 内置 AI 引擎产物（cjh.exe + 4 DLL + SHA256SUMS）
├── scripts/                 # setup / test / run-dev（bash 为准，.bat 只委托）
├── packaging/               # 便携包与「真·单文件」打包
├── samples/                 # 样本工程与真机证据图
├── docs/                    # 方案、路线图、进度、复盘、ADR、交接、飞轮技术文档
└── targets/                 # sync 派生（.gitignore 忽略；勿手改，check 会判漂移）
    ├── desktop/             #   桌面可执行（launcher 只调 lingqu.build()）
    └── ohos/                #   鸿蒙 HAP 工程（DevEco + build-hap.sh）
```

**与 cjh 的关系：它是执行者，工具是它的手**（[`AGENTS.md`](AGENTS.md) §0.1 / ADR **D-015**）。
cjh 以 web 模式被驱动：`cjh web --port 8765 --bind 127.0.0.1`，对外 REST + WS。
就绪判据只有一条（`GET /api/health` 200）；**复用优先**（8765 上已有 cjh 就不抢不杀）；
**只绑回环**；随包产物 **4 个文件逐个 SHA256** 校验不过绝不解包、不执行。

**FAQ：为什么不集成 Claude Code / OpenCode 这类通用 agent，而非要 cjh？**

先拆层：**模型层本来就是开放的**——cjh 是 harness 不是模型，设置页可选 openai 兼容 /
anthropic 接入协议，DeepSeek / OpenAI / Gemini / 通义 等 LLM 随便接。被选定的只是
**harness 层**（驱动模型干活的引擎），换通用 agent CLI 会撞上四堵墙：

1. **鸿蒙 PC 可运行性（决定性）**：通用 agent CLI 依赖 Node/Python 运行时，而鸿蒙 PC 上
   跑不了这些运行时——**能跑在鸿蒙 PC 的仓颉 agent 引擎，cjh 是唯一路线**；且 cjh 的
   Windows / Linux / 鸿蒙三端形态统一，迁移工具本身也要"被迁移"时同样适用；
2. **小巧可内嵌 + 协议干净（项目思路成立的前提）**：通用 agent **动辄数百 MB**（自带运行时与依赖树），既不方便内嵌进桌面产物，接入协议也各不相同、未必方便集成；cjh **单文件 ~18MB**、以标准 REST + WS 对外（就绪判据一条 `GET /api/health`），与外壳同为仓颉、整个桌面产物是**一个 main.exe**（cjh 成 PE 资源运行期释放）——**正因为有它这样小巧且易集成的引擎，「桌面工作台内置完整 agent」这个项目思路才成立**；换通用 agent 会把"10MB 级轻量"打回 Electron 时代；
3. **编排件是共同设计的**：任务书（autoport）、失败现场自动拼提问、agent 轨迹观测 /
   停滞判定 / 轮次预算、审批卡、技能回流（`t2h:skill` → system prompt）、经验四段式落档
   （`t2h:notes`）——这些与 lingqu 的落档/证据体系咬合，换 harness 全部重做；
4. **安全与可控**：进程外只绑 127.0.0.1（不少 harness 默认 `0.0.0.0` 且无鉴权）、
   SHA256 验不过不解包不执行、token 只走环境变量绝不落盘；且 cjh 是 MIT 自有仓——
   缺口走 issue/PR/fork 分支先行的回馈闭环已实测跑通（`docs/上游回馈-cjh.md`）。

**加一条命令要三处联动**（漏一处就是运行期报错，`cj-tauri check` 会拦）：
`src/main.cj` 注册 → `assets/capabilities/default.json` 放行 → `assets/ui/index.html` 调用。

---

## 🧰 命令表

**`t2h:*` 命令（37 条，UI 与 CLI 共用同一套实现）**

| 组 | 命令 |
|---|---|
| 环境 / 工程 | `env` · `git_clone` · `quit` · `ui_report` |
| 分析 | `scan` · `deps` |
| 改造 | `port` · `revert` · `decisions` · `diagnose` |
| 构建与装配 | `build` · `hap` · `sign` · `deploy` · `verify` |
| 交付物 | `resume` · `report` · `batch` |
| AI | `skill` · `agent_context` · `cli_run` · `ai_brief` · `ai_decide` · `migrate` · `migrate_status` · `migrate_cancel` · `autoport_start` · `autoport_status` · `autoport_stop` · `agent_trace` |
| 引擎托管 | `cjh_status` · `cjh_deploy` · `cjh_start` · `cjh_models` · `cjh_settings` · `cjh_settings_save` |
| 经验（飞轮） | **`notes`**（`list` / `append` / `export` / **`suggest`** / **`archive`**） |

**`lingqu-cli` 子命令（20 条）**：`migrate` `scan` `deps` `port` `revert` `decisions` `diagnose` `build` `hap`
`sign` `deploy` `verify` `report` `batch` `resume` `env` `skill` `agent_context` `git_clone` **`notes`**
（`--json` 输出；GUI 专属的 `quit` / `cjh_*` 不开放给 agent）

```bash
lingqu-cli notes --action append --path . --body .lingqu/note-in.json   # 经验：内容走文件（§4-119）
lingqu-cli notes --action list --path .                                  # 看这个工程攒了几条
lingqu-cli notes --action export --path .                                # 整份 markdown
```

---

## 🖥 平台与验证范围

| 项 | 状态 |
|---|---|
| **开发机（本仓实测）** | Windows 11 + 仓颉 SDK 1.2.1 + DevEco SDK + WebView2；桌面产物与 CLI 双绿 |
| **鸿蒙 PC 真机** | HAD-W32 / HarmonyOS 7.0.0.111 / API 26：装机、启动、ArkWeb 渲染、可用率清单均已实测（habit-tree / EcoPaste / dbx / rust-music / note-gen / cc-switch 等样本） |
| **Linux** | 脚本与门禁按跨平台写（bash 为准）；**本轮未在 Linux 上实跑**——如实标注，不写"已支持" |
| **鸿蒙端外壳** | `targets/ohos` 可派生并可打包（`build-hap.sh`）；灵渠自身作为鸿蒙应用的完整链路**未验证** |

---

## 📚 文档地图

| 文档 | 什么时候读 |
|---|---|
| [`docs/灵渠(lingqu)项目介绍.md`](docs/灵渠%28lingqu%29项目介绍.md) | **想完整了解项目定位、行业痛点与六大核心能力时**：面向读者的一篇深度介绍（背景 → 对比表 → 能力拆解 → 交付价值） |
| [`docs/迁移指南.md`](docs/迁移指南.md) | **要迁一个真实 Tauri 应用时**：8 步流程每步信什么、高频坑速查、卡住的三级递进、样本实证 |
| [`docs/P3-出口判据1-验证方案.md`](docs/P3-出口判据1-验证方案.md) | **P5 交叉编译跑通后**：依赖矩阵预测力的对照口径（Recall ≥80%）、执行八步与对照表模板 |
| [`docs/P5-流水线Linux执行方案.md`](docs/P5-流水线Linux执行方案.md) | **在 Linux 上补环境跑流水线时**：本机现状探测、环境就绪清单（每项带验证命令）、9 步首跑序列与判据、风险预案 |
| [`docs/AI自进化飞轮.md`](docs/AI自进化飞轮.md) | **要动"经验 / 指纹 / 技能怎么长出来"这条链路时**（五层结构、候选门槛、人工闸门、演进路线） |
| [`docs/任务书规范.md`](docs/任务书规范.md) | **改 `src/autoport.cj` 的任务书时**（27 个必备小节与触发条件、缺了会怎样、能力该写进哪一层、怎么验收"给全了"） |
| [`docs/经验入库规则.md`](docs/经验入库规则.md) | **改 `pitfalls.md` / 指纹库 / 规则库之前**（三条件 + 三追问、四段→三段映射与示例、反例、PR 清单） |
| [`AGENTS.md`](AGENTS.md) | **改代码前必读**：门禁、架构契约、编码规范、**§4 索引（必查 12 条 + 检索式）** |
| [`docs/踩坑清单.md`](docs/踩坑清单.md) | **遇到报错原文/具体症状时按需查**：304 条踩坑（原 `AGENTS.md` §4，编号不变），**不进提示词** |
| [`CHANGELOG.md`](CHANGELOG.md) | 每个版本做了什么（现象 → 根因 → 处置，含实测证据） |
| [`docs/进度记录.md`](docs/进度记录.md) | 每轮做了什么、验证到什么程度、下一步 |
| [`docs/会话交接.md`](docs/会话交接.md) | 换会话 / 换机器怎么接（30 分钟上手） |
| [`docs/需求追踪.md`](docs/需求追踪.md) | 质量目标 → 功能 → 界面 → 证据 的追踪矩阵 |
| [`docs/实施路线图.md`](docs/实施路线图.md) | P0–P8 阶段任务与出口判据 |
| [`docs/设计决策记录.md`](docs/设计决策记录.md) | ADR：D-001~D-021（含 D-015 方向、D-017/018 签名边界、D-019 选工程三路、D-020 A4 口径、D-021 用户级认知层） |
| [`docs/自动签名实战复盘.md`](docs/自动签名实战复盘.md) | 自动签名的六个坑 + 协议细节 + 可照抄手册 |
| [`docs/开发环境.md`](docs/开发环境.md) | 环境变量表、构建命令、按报错原文索引的排查表 |
| [`docs/集成cjh.md`](docs/集成cjh.md) · [`docs/上游回馈-cjh.md`](docs/上游回馈-cjh.md) | cjh 集成协议；发现的上游缺口与建议 |
| [`skills/t2h-ohos-port/`](skills/t2h-ohos-port/SKILL.md) | 给 agent 的移植技能（含 `references/signing.md` 签名配方、`pitfalls.md` 踩坑指纹） |
| [`docs/ui-mockup.html`](docs/ui-mockup.html) | 界面效果图（浏览器直接打开；显式标注"示意"） |

---

## 🗺 路线与质量目标

```
P0–P6 ✅  外壳 / 对话通道 / 扫描 / 依赖 / 改造 / 构建·HAP·签名·部署 / 验证·报告
P7   ✅  5 个 A1 样本 8 步 8/8 + 四份落档全齐（EcoPaste 85 / dbx 83 / rust-music 100 / m3u8dl-tauri 80 / note-gen 100，均值 89.6%）；追加样本 cc-switch 8/8、verify 100%（2026-12-17 收口）
         对照评测见 docs/评测报告.md（B0/B1 未实测，如实标注）
P8   ✅  迁移指南（docs/迁移指南.md）+ 开源门面（README / LICENSE / 贡献 / 安全）
        飞轮阶段 1–4 已完成（0.39.56–0.39.113）；合并评审仍由人/CI 把关
```

**质量目标（逐条证据见 [`docs/需求追踪.md`](docs/需求追踪.md)）**

| 编号 | 目标 | 现状 |
|---|---|---|
| A1 | 5 个真实开源 Tauri 应用迁移验证 | ✅ 达成（5/5 完整链，四份落档全齐；追加样本 cc-switch 100%） |
| A2 | 迁移分析覆盖率 100% | ✅ 达成（C1 100%、C2 83.3~99.3%，5 份人工基线） |
| A3 | 单应用平均人工介入 ≤ 5 处 | ✅ 达成（1.6 处/应用，8 处 / 5 应用） |
| A4 | 鸿蒙电脑核心功能可用率 ≥ 80% | ✅ 达成（五样本 ≥80%、均值 89.6%：EcoPaste 85 · dbx 83 · rust-music 100 · m3u8dl-tauri 80 · note-gen 100；能力位 16 app / 4 limit = 80%；追加 cc-switch 100%） |
| A5 | 开源 + 迁移指南 | ✅ 达成（双端开源 MIT；[`docs/迁移指南.md`](docs/迁移指南.md) 157 行；LICENSE/CONTRIBUTING/SECURITY 齐） |

---

## 🤝 参与贡献

欢迎 issue 与 PR，但请先读 [`CONTRIBUTING.md`](CONTRIBUTING.md)：**任何代码改动都要过六项门禁**，
bug 修复要"先写复现用例再修"，行为变更要给可观测证据，文档同批更新。
安全相关问题（密钥、证书口令、Token）请不要开公开 issue，见 [`SECURITY.md`](SECURITY.md)。

## 📄 许可

[MIT](./LICENSE) © 2026 yangyongzhen。上游依赖：[cj-tauri](https://atomgit.com/qq8864/cj-tauri)、
[cjh](https://atomgit.com/qq8864/cjh)（同为 MIT），仓颉语言与 stdx 见[官网](https://cangjie-lang.cn)。
