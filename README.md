<div align="center">

# 灵渠 · Lingqu

**Tauri 应用 → 鸿蒙 PC 的开箱即用一站式 AI 迁移台**

**开箱即用**——内置 AI 引擎随包分发（SHA256 校验、自动拉起），装上就能用，不用先配一套 agent 运行时；
**全程可视化**——8 屏工作台把每一步的落档、证据与卡点摊在界面上，不必去翻文件猜它走到哪了。

把「照几千字踩坑笔记手工移植一个 Tauri 应用」变成**一条命令 + 一份带证据的迁移报告**；
而且**踩过的坑会自己长成下一轮的规则、指纹与技能**。

[![Release](https://img.shields.io/badge/release-v0.39.240-00868B)](./CHANGELOG.md)
[![Tests](https://img.shields.io/badge/tests-896%20passed-2ea44f)](./scripts/test.sh)
[![Gates](https://img.shields.io/badge/gates-6%2F6%20green-2ea44f)](#-测试与质量)
[![Language](https://img.shields.io/badge/language-Cangjie%20%2F%20Rust%20%2F%20ArkTS-00868B)](https://cangjie-lang.cn)
[![Platform](https://img.shields.io/badge/platform-Windows%20→%20HarmonyOS%20PC-lightgrey)](#-平台与验证范围)
[![License](https://img.shields.io/badge/license-MIT-2ea44f)](./LICENSE)
[![Live Demo](https://img.shields.io/badge/live%20demo-%E5%9C%A8%E7%BA%BF%E9%A2%84%E8%A7%88-6c8cff)](https://yangyongzhen.github.io/lingqu/)

[**🖥 在线预览界面（GitHub Pages）**](https://yangyongzhen.github.io/lingqu/) · [30 秒了解](#-30-秒了解) · [为什么是它](#-为什么是它) · [AI 自动进化飞轮](#-ai-自动进化飞轮本项目的特色) · [截图](#-截图) · [能力矩阵](#-能力矩阵) · [用户使用指南](#-用户使用指南下载即用) · [快速开始](#-快速开始) · [测试与质量](#-测试与质量) · [架构](#-架构) · [命令表](#-命令表) · [文档](#-文档地图) · [路线](#-路线图) · [更新日志](./CHANGELOG.md) · [**📖 项目介绍**](docs/灵渠%28lingqu%29项目介绍.md)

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
> that the next run consumes. 896 unit tests, six local gates, MIT.

---

## 🧱 技术基础

本项目**站在两个已开源项目之上**，不复刻基础件、聚焦迁移工具链本身：外壳 / UI 框架 [**cj-tauri**](https://atomgit.com/qq8864/cj-tauri)（仓颉 + 系统 WebView 的跨端应用框架）与内置 AI 引擎 [**cjh**](https://atomgit.com/qq8864/cjh)（仓颉 Coding Agent Harness，进程外 REST + WS）——两者同为本人开源（MIT），已分别在桌面与鸿蒙真机验证。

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

> 逐版变更与实测证据见 [`CHANGELOG.md`](./CHANGELOG.md)；当前版本 **v0.39.240**。

---

## 💡 为什么是它

把灵渠和「拿一堆散装脚本/技能包 + 让 AI 现场发挥」的路线放在一起比，差异不在单个功能，而在**形态**：

| | 传统「技能包 / 散装 CLI」路线 | **灵渠** |
|---|---|---|
| **感知全景** | 雁过不留痕：技能是静态文档，agent 撞了什么坑、走到哪一步、哪步卡住——散落在会话与日志里，**没有一处能看到移植的全貌** | **8 步流水线全程落档**（`.lingqu/<步骤>/<工程>.json`）：迁移画像、依赖矩阵、改造 diff、构建闸门、真机证据——**每一步都看得见、可断点、可回滚** |
| **生命周期** | 一次会话 = 一次搬运：会话关了，上下文就没了；换个应用、隔两周再回来，从零开始 | **断点续迁 + 任务状态机**：工程停在哪一步、哪些过了哪些没过，落档说了算；随时接着跑 |
| **迁移质量** | 「跑完了」≈「能用了」：退出码 0 就算成功，白屏、旧 `.so`、假安装都发现不了 | **落档说了算 + 六项门禁 + 真机证据链**：判定字段写进 JSON 才算通过；真机截图 / hilog / dumpLayout 四段判据，报告里「100%」和「尚未验证」不会打架 |
| **知识底座** | agent 靠模型记忆答鸿蒙 API 语义：训练数据旧了就猜错，猜错就白烧一轮交叉编译 | **内置华为开发者知识库 MCP**：任务书写死"何时该查、结论带出处"——agent 先检索鸿蒙官方 RAG 再动手 |
| **经验沉淀** | 技能包靠人写人维护：写完就旧，AI 撞到新坑也无法自行记账 | **AI 自动进化飞轮**：agent 自己写经验（四段式）、机器攒未命中证据、人只做裁决——指纹 / 规则 / 技能**从真实迁移里长出来**，下一个应用自动吃上 |
| **上手成本** | 用户自己装环境、找技能、配 prompt、拼 CLI | **开箱即一台完整工作台**：内置 AI 引擎随包分发（SHA256 校验、自动拉起），47 个 `t2h:*` 命令 + 26 条 CLI 子命令；一条 `migrate` 从源码到真机 |
| **谁来干活** | 人写 prompt 驱动 AI，AI 每一步都要人盯着 | **agent 是执行者，工具是它的手**（ADR D-015）：任务书交出去，AI 自己跑流水线；停滞/超预算才叫人，人工介入逐次记录 |

一句话：**技能包给 AI 一本攻略书，灵渠给 AI 一条带闸门的流水线和一个会自己写攻略的大脑。**

**为什么不做成命令行或纯 skills 形式？**（命令面我们其实保留了——`lingqu-cli` 26 条子命令就是给 AI 用的；这里回答的是"给人的形态"为什么是桌面可执行工具）

- **纯 skills 通用但雁过不留痕**：技能是静态文档，迁移走到哪一步、撞了什么坑全散在会话与日志里；用户还要自己挑 agent、装环境、找技能、配集成；
- **纯 CLI 对人不够友好**：证据要自己翻 `.lingqu/` 落档，流水线全景、断点状态、风险分级没有一眼可见的地方；
- **桌面可执行工具把这层全包了**：8 屏导航、内置智能体 cjh、落档即证据、六项门禁、断点续迁、数据飞轮内建；CLI 面仍在（给 AI 与自动化），但人面对的是工作台，不是一堆命令。

顺带说明：**skills 本项目也有**——[`skills/t2h-ohos-port/`](skills/t2h-ohos-port/SKILL.md)（SKILL.md + 11 篇 references）就是给 agent 的移植技能，飞轮回流通道会把它装进 agent 的技能库。

---

## 🧩 已验证的迁移样本

灵渠不拿玩具工程充数——下面都是**真实开源 Tauri 应用**，已经迁到鸿蒙 PC 上装得上、起得来、界面出得来，
每条都挂可复查的证据（`.lingqu/<步骤>/<工程>.json` 落档 + 真机截图 + 迁移报告）。

| 样本（上游） | 是什么 | 鸿蒙移植版 | 验证结果 |
|---|---|---|---|
| **[cc-switch](https://github.com/farion1231/cc-switch)** | Claude Code / Codex / Gemini CLI 配置管理器（Tauri v2 + React） | [**cc-switch-ohos-port**](https://atomgit.com/qq8864/cc-switch-ohos-port) | 8 步 **8/8**；移植验收 **100%**（`verify` 7/7 pass，platform-api / events 均 pass）；真机首屏正常渲染 |
| **[note-gen](https://github.com/codexu/note-gen)** | AI 笔记 / 写作工具（Tauri v2 + Next.js） | [**note-gen-ohos**](https://atomgit.com/qq8864/note-gen-ohos) | 8 步 **8/8**；移植验收 **100%**（2026-12-26 真机复验：6/6 有结论通过，`launch`/`platform-api` 均 pass、`events` 未测；`deploy` 改设备端过滤流自采页面证据后 `pageLoaded=true`）；signed HAP 33.6 MB |
| **[EcoPaste](https://github.com/EcoPasteHub/EcoPaste)** | 跨平台剪贴板管理工具（Tauri 2 + Vue，7.6k★） | [**ecopaste-ohos**](https://atomgit.com/qq8864/ecopaste-ohos) | 8 步 **8/8**；移植验收 **85%**（剪贴板在鸿蒙三方应用不可用，登记为平台限制） |
| **[dbx](https://github.com/t8y2/dbx)** | 轻量跨平台数据库客户端（Rust + Tauri + Vue） | [**dbx-ohos**](https://atomgit.com/qq8864/dbx-ohos) | 8 步 **8/8**；移植验收 **83%**；signed HAP 99.6 MB，真机界面可见 |
| **[habit-tree](https://atomgit.com/qq8864/habit-tree)** | 习惯养成打卡（Tauri 2 + redb 本地库） | [**habit-tree `ohos` 分支**](https://atomgit.com/qq8864/habit-tree/tree/ohos) | 8 步 **8/8**；移植验收 **100%**；人工介入 0 处 |
| **[m3u8dl-tauri](https://atomgit.com/qq8864/m3u8dl-tauri)** | m3u8 视频下载器（Tauri 2 + 子进程编排） | [**m3u8dl-tauri-ohos**](https://atomgit.com/qq8864/m3u8dl-tauri-ohos) | 8 步 **8/8**；移植验收 **80%**（4 处平台限制的降级方案待真机复验） |
| **[rust-music](https://atomgit.com/qq8864/rust-music)** | 音乐播放器（Rust + Tauri 2） | [**rust-music-ohos**](https://atomgit.com/qq8864/rust-music-ohos) | 8 步 **8/8**；移植验收 **100%**；真机起得来 |
| **[juCang / 聚藏](https://atomgit.com/qq8864/juCang)** | 收藏聚合阅读器（Tauri 2 + React 19） | 未单独开源 | HAP 出包 + 真机启动；旧口径 85%，`events` 待真机实测 |
| **[HuLa](https://github.com/HuLaSpark/HuLa)** | 跨平台即时通讯桌面应用（Rust + Vue3 + Tauri） | [**hula-ohos**](https://atomgit.com/qq8864/hula-ohos) | 8 步 **8/8**；移植验收 **83%**；真机完整渲染登录页（登录后多窗口未打通） |

> **口径**：通过率只数**移植验收项**（装得上 / 起得来 / 渲染得出 / 前端资源进包 / IPC 与事件通道 / 平台能力有落地等价物）；
> 原应用自己的业务功能只作冒烟记录、**不判失败**——理由见 [`docs/设计决策记录.md`](docs/设计决策记录.md) ADR **D-020**，
> 逐项状态见 [`docs/需求追踪.md`](docs/需求追踪.md)。其余压测样本与完整台账见 [`docs/进度记录.md`](docs/进度记录.md)。

---

## 🚀 AI 自动进化飞轮（本项目的特色）

迁移工具的通病是**每次迁移都从零开始**：这次的报错、这次的绕法，写在会话里、日志里、人的脑子里，
下一个应用再来一遍。灵渠把它做成一个**闭环**：干活的 agent 自己写经验，机器攒证据，人只做裁决。

![AI 自动进化飞轮](docs/imgs/flywheel.png)

**每一次迁移的经验都自动沉淀**——不用人催、不用人记：agent 在迁移途中把学到的写进
`<工程>/.lingqu/notes/<工程>.md`，未命中的报错自动进台账，攒够次数进入候选池。

**关键设计（为什么不是"让 AI 自己改技能库"）**

| 决策 | 理由 |
|---|---|
| 认知层**不许全自动写** | 指纹与规则会**直接指挥 agent 改用户工程**（动 `Cargo.toml` / `lib.rs` / `hvigorfile.ts`）——人复核一条规则 5 分钟，一条错规则毁掉一个样本的可信度 |
| **不热替换**本地 `skills/` | 技能正文进 **system prompt**，热替换 = prompt 漂移：行为变了却没人知道为什么 |
| 只记**验证过**的事 | 四段里的「修法」必须是实际生效的那个；空标题直接拒绝写盘 |
| 次数 = 可信度代理 | 1 次可能是命令写错，≥2/≥3 次基本就是系统的脾性 |
| 内容走**文件**不走参数 | 仓颉程序在 Windows 上接不了非 ASCII 的 `argv`（`AGENTS.md` §4-119）→ `--body <json>` |

**不登录、不想贡献，飞轮照样转**：经验/台账/候选池全部落在本机 `.lingqu/` 下，裁决入库的
默认去处是**用户级认知层** `~/.lingqu/flywheel/`（离线可用，`t2h:skill` 装回 agent）；向公共技能仓提 PR 是**可选的分享**。

> 完整技术文档：[`docs/AI自进化飞轮.md`](docs/AI自进化飞轮.md)；
> 入库标准与格式：[`docs/经验入库规则.md`](docs/经验入库规则.md)。

---

## 📸 截图

> **🖥 想先点一下看看？** [**在线预览界面（GitHub Pages）**](https://yangyongzhen.github.io/lingqu/) ——
> 8 屏工作台的**可交互静态页**（`docs/ui-mockup.html` 原样发布，单文件、零外部依赖，手机也能看）。
> ⚠️ 那一页是**版面与交互示意**（示例数据），不是某次真实运行的结果；真实数字看下面的真机截图与落档读数。

**① 工作台（真实窗口，1280×840）** — 左栏 8 屏导航与六项徽标、中栏当前步骤、右栏 AI 面板。

![工作台](docs/imgs/workbench.png)

**⑦ 迁移报告屏（真实落档生成）** — 结论一行、风险分级、三段式正文（做了什么 / 没做什么 / 需要你做什么）与迁移矩阵。

![迁移报告](docs/imgs/report.png)

**真机侧（鸿蒙 PC，HAD-W32 / HarmonyOS 7.0.0.111 / API 26）** — Rust+ArkWeb 混合应用在真机上的运行画面：

![鸿蒙真机上的 Rust+ArkWeb 应用](docs/imgs/ohos-music-screenshot.jpg)

### 八屏全流程（真实窗口 · 1936×1048 · 逐屏抓取）

`LINGQU_UI_PROBE=shots` 让页面自己按左栏顺序走一遍 8 屏；**每个数字都由 `.lingqu/` 落档回投**，不是示例值。

| ① 一键迁移 | ② 项目 / 环境 |
|---|---|
| ![一键迁移](docs/imgs/ui-01-migrate.png) | ![项目与环境](docs/imgs/ui-02-env.png) |
| **③ 迁移画像** | **④ 依赖扫描** |
| ![迁移画像](docs/imgs/ui-03-profile.png) | ![依赖扫描](docs/imgs/ui-04-deps.png) |
| **⑤ 规则改造** | **⑥ 构建打包** |
| ![规则改造](docs/imgs/ui-05-port.png) | ![构建打包](docs/imgs/ui-06-build.png) |
| **⑦ 真机验证** | **⑧ 迁移报告** |
| ![真机验证](docs/imgs/ui-07-verify.png) | ![迁移报告](docs/imgs/ui-08-report.png) |

---

## 📋 能力矩阵

| 能力 | 状态 | 证据 / 入口 |
|---|---|---|
| **8 步迁移流水线**：扫描 → 依赖矩阵 → 规则改造 → 交叉编译 → HAP 装配 → 签名 → 真机部署 → 真机验证（+ 报告 / 断点续迁 / 批量矩阵） | ✅ 全部落地 | `t2h:scan/deps/port/build/hap/sign/deploy/verify/report/resume/batch` |
| **规则改造**（确定性，幂等可回滚） | ✅ **34 条规则** | `R2-PORT-001…034`（清单见 `src/port/rules.cj`，逐条判据见 [`CHANGELOG.md`](./CHANGELOG.md)） |
| **错误指纹库**（命中不调模型） | ✅ **30 条错误指纹** | `FP-001…FP-032`（`FP-008/009` 为空位、保留编号），`t2h:diagnose` 命中即给修法 |
| **HAP 装配 + 闸门** | ✅ 真机 15 MB 级产物 | 点名校验 `lib<module>.so`、前端指纹闸（`.so` 内嵌 AssetKey ↔ `dist/`） |
| **HAP 包自签名**（AGC 云生成 + 本地签名链） | ✅ 真机打通，全程摆脱 DevEco Studio | 纯仓颉 AES-128-GCM 解密口令 + hap-sign-tool；`sign --auto` → `signed=true` + 真机装机 |
| **真机部署与验证** | ✅ 多个真实样本 | `hdc install` / `aa start` / `hilog` / `uitest dumpLayout` 四段判据；逐样本读数见样本表 |
| **AI 一体化**：一键迁移 + 把任务书交给 cjh 让它自己干 | ✅ 实机跑过 | `t2h:migrate` / `t2h:autoport_*` |
| **报告**：三段式 + 风险分级 | ✅ | `t2h:report`；AI 路径跑完自动出报告 |
| **AI 自动进化飞轮**：经验落盘 + 未命中台账 + 候选池 → 认知层 | ✅ 实现并持续实测 | `t2h:notes` / `t2h:diagnose`；文档见 [`docs/AI自进化飞轮.md`](docs/AI自进化飞轮.md) |
| **系统能力位矩阵**（20 项 × 鸿蒙实测 / 处置） | ✅ `app` 16 / `limit` 4 / `unknown` 0（可用率 80%） | `t2h:capability` + `lingqu-cli capability`；清单在 `src/capability.cj`，明细见 [`docs/A4能力位矩阵.md`](docs/A4能力位矩阵.md) |

---

## 🚀 用户使用指南（下载即用）

面向**直接使用**灵渠的用户：不需要仓颉 SDK、DevEco 或任何开发环境。

### 1. 下载并运行

到 [AtomGit Releases](https://atomgit.com/qq8864/lingqu/releases) 或 [GitHub Releases](https://github.com/yangyongzhen/lingqu/releases) 下载 Windows 单文件产物 `lingqu-<版本>-win-x64-full.zip`，解压后**双击 `main.exe`** 即可运行（AI 引擎 cjh 已随包分发，首次启动自动释放并校验，不需要安装 Node / Python 等运行时）。

### 2. 配置模型

打开工作台「**设置**」，填入模型服务商的 **Base URL / API Key / 模型名**（可选 OpenAI 兼容 / Anthropic 接入协议等），测试连通后保存。

> **模型能力要求**：需要模型支持**视觉（读图 / 多模态）能力**——用于最后的**真机截图验证**环节；**其他能力不做限制**。

### 3. 选择或克隆要迁移的项目

- 直接**选择**本机已有的 Tauri 工程目录（工程栏右侧「选择…」）；或
- 点「**克隆…**」，输入**要移植项目的 URI / Git 地址**（如 `https://atomgit.com/…/habit-tree.git` 或 `git@host:org/repo.git`）后点「开始克隆」，克隆完成会自动设为当前工程。

### 4. 连接鸿蒙真机

- **建议一开始就用 USB 线接上真机**（解锁屏幕并允许 HDC / USB 调试），后续部署与真机验证会直接使用它。
- 如果使用**无线调试**：请在**聊天窗口里告知内置 cjh 引擎无线调试的 IP 和端口**（例如 `192.168.x.x:46163`），cjh 会按你提供的信息连接设备。

### 5. 一键迁移

点「**🤖 开始 AI 自动迁移**」（`t2h:autoport_start`）：内置 cjh 自己读落档、改代码、交叉编译、打 HAP、签名、装机、真机验证并生成报告；只有需要你拍板（如 AGC 登录授权、签名选择）时才会叫你。进度、证据与风险分级都落在 `.lingqu/` 并显示在工作台 8 屏中——**落档说了算**。

---

## ⚡ 快速开始

> 面向开发者 / 从源码构建；普通用户请直接看上方 [用户使用指南](#-用户使用指南下载即用)。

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
lingqu-cli port   --path <工程>            # 34 条规则改造（幂等 / 可回滚 / 决策可审计）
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
[2] 业务包 cjpm test       896 例 / 79 个 *_test.cj，FAILED=0 且 ERROR=0
[3] cj-tauri check        清单校验 + 骨架漂移 + 能力三方比对（声明 × 插件自述 × 实际装配）
[3b] 页面脚本语法          抽出 index.html 的 <script> 块逐个 node --check
[4] targets/desktop build  骨架侧也要编得过且零警告
[5] cli build             AI 用的命令行入口也要编得过且零警告
```

| 质量手段 | 具体做法 |
|---|---|
| **测试只测纯函数** | 进程 / 网络 / WebView2 / 真机部署**不在单测里给出与实机不符的结论**，这类以实机为准；896 例覆盖扫描器、依赖解析、规则改造、HAP 闸、签名判定、风险分级、真机探针等 |
| **bug 先红后绿** | 修 bug 必须先写复现用例（红）再修（绿） |
| **零警告是硬判据** | 门禁统计 `warning:` 行数并**打印明细**（只报条数等于没检查） |
| **界面可自动断言** | `t2h:ui_report` 回投版面指标（grid 列宽 / 当前屏 / JS 错误数 / 面板状态 / 200+ 字段）落 `.lingqu/ui-report.{json,log}` |
| **落档即证据** | 每步判定写 `<工程>/.lingqu/<步骤>/<工程>.json`，报告、风险分级、断点板、矩阵全部只读落档，不猜 |
| **真机口径不靠退出码** | `hdc` 失败也返回 0 → 只按输出文本判；界面是否真画出来用 `uitest dumpLayout` 断言 |
| **踩坑清单** | [`docs/踩坑清单.md`](docs/踩坑清单.md) **304 条**（按需查、不进提示词），每条写"现象 → 根因 → 正确做法" |

**为什么没有云端 CI**：编译链依赖仓颉 SDK 1.2.1 + stdx + cj-tauri 框架 + DevEco/OHOS NDK（真机步骤还要设备），
公开 CI runner 装不全这些；所以门禁**内置在仓里**（`scripts/test.sh`，跨平台 bash + `.bat` 委托），
本地一条命令复现。真机步骤以落档与证据图为准。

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
│   ├── main.cj              # build(): AppSpec —— 命令注册 / 生命周期接线（47 条 t2h:*）
│   ├── notes.cj             # ★ 本地经验（AI 飞轮的经验层）
│   ├── diagnose_miss.cj     # ★ 未命中指纹台账（AI 飞轮的证据层）
│   ├── autoport.cj          # 把任务书交给 cjh；agent 轨迹观测 / 停滞判定 / 轮次预算
│   ├── migrate.cj / resume.cj / batch*.cj      # 一键迁移 / 断点续迁 / 5 样本矩阵
│   ├── port/                # 规则库（R2-PORT-*）+ 错误指纹 + 回滚表
│   ├── compiler/            # 交叉编译 / HAP / 部署 / 签名（含纯仓颉 AES-128-GCM）
│   ├── report/ report_feed.cj                  # 三段式报告 + 风险分级
│   ├── skill_install.cj     # 把技能装进 cjh（飞轮回流通道）
│   └── tests/               # 79 个 *_test.cj（896 例，纯函数口径）
├── cli/                     # lingqu-cli：给 AI agent 用的命令行入口（26 条子命令，--json 输出）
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

模型层本来就是开放的——cjh 是 harness 不是模型，设置页可选 openai 兼容 / anthropic 接入协议，DeepSeek / OpenAI / Gemini / 通义等 LLM 随便接。被选定的只是 **harness 层**，换通用 agent CLI 会撞上四堵墙：

1. **鸿蒙 PC 可运行性（决定性）**：通用 agent CLI 依赖 Node/Python 运行时，鸿蒙 PC 跑不了；能跑在鸿蒙 PC 的仓颉 agent 引擎，cjh 是唯一路线；
2. **小巧可内嵌 + 协议干净**：cjh 单文件 ~18MB、标准 REST + WS 对外，与外壳同为仓颉；整个桌面产物是**一个 main.exe**（cjh 成 PE 资源运行期释放）；
3. **编排件是共同设计的**：任务书、agent 轨迹观测 / 停滞判定 / 轮次预算、技能回流、经验四段式落档，都与灵渠的落档/证据体系咬合；
4. **安全与可控**：只绑 `127.0.0.1`、SHA256 验不过不解包不执行、token 只走环境变量；cjh 是 MIT 自有仓，缺口走 issue/PR/fork 分支先行的回馈闭环已实测跑通（[`docs/上游回馈-cjh.md`](docs/上游回馈-cjh.md)）。

**加一条命令要三处联动**（漏一处就是运行期报错，`cj-tauri check` 会拦）：
`src/main.cj` 注册 → `assets/capabilities/default.json` 放行 → `assets/ui/index.html` 调用。

---

## 🧰 命令表

**`t2h:*` 命令（47 条，UI 与 CLI 共用同一套实现）**

| 组 | 命令 |
|---|---|
| 环境 / 工程 | `env` · `git_clone` · `quit` · `ui_report` |
| 分析 | `scan` · `deps` |
| 改造 | `port` · `revert` · `decisions` · `diagnose` |
| 构建与装配 | `build` · `hap` · `sign` · `deploy` · `verify` |
| 交付物 | `resume` · `report` · `batch` · `export` |
| AI | `skill` · `agent_context` · `cli_run` · `ai_brief` · `ai_decide` · `migrate` · `migrate_status` · `migrate_cancel` · `autoport_start` · `autoport_status` · `autoport_stop` · `agent_trace` |
| 引擎托管 | `cjh_status` · `cjh_deploy` · `cjh_start` · `cjh_models` · `cjh_settings` · `cjh_settings_save` |
| 经验（飞轮） | `notes`（`list` / `append` / `export` / `suggest` / `archive`） · `refs`（文档↔补丁关联 `list` / `review` / `append`；④/⑦ 屏可展开卡片按它回读） |

**`lingqu-cli` 子命令（26 条，`--json` 输出）**：
`migrate` `scan` `deps` `port` `revert` `decisions` `diagnose` `capability` `build` `hap` `sign` `deploy` `verify`
`probe` `report` `export` `batch` `autoport` `resume` `env` `notes` `refs` `skill` `agent_context` `git_clone` `pr`

```bash
lingqu-cli notes --action append --path . --body .lingqu/note-in.json   # 经验：内容走文件（§4-119）
lingqu-cli notes --action list --path .                                  # 看这个工程攒了几条
lingqu-cli notes --action export --path .                                # 整份 markdown
lingqu-cli refs --action review --path . --patch <规则号或文件>          # 复查补丁：原文摘录 + 设备验证记录（#36）
```

---

## 🖥 平台与验证范围

| 项 | 状态 |
|---|---|
| **开发机（本仓实测）** | Windows 11 + 仓颉 SDK 1.2.1 + DevEco SDK + WebView2；桌面产物与 CLI 双绿 |
| **鸿蒙 PC 真机** | HAD-W32 / HarmonyOS 7.0.0.111 / API 26：装机、启动、ArkWeb 渲染、可用率清单均已实测 |
| **Linux** | 脚本与门禁按跨平台写（bash 为准）；**当前开发机以 Windows 为主，Linux 未随每轮重跑** |
| **鸿蒙端外壳** | `targets/ohos` 可派生并可打包（`build-hap.sh`）；灵渠自身作为鸿蒙应用的完整链路**未验证** |

---

## 📚 文档地图

| 文档 | 什么时候读 |
|---|---|
| [`docs/灵渠(lingqu)项目介绍.md`](docs/灵渠%28lingqu%29项目介绍.md) | **想完整了解项目定位、行业痛点与核心能力时** |
| [`docs/迁移指南.md`](docs/迁移指南.md) | **要迁一个真实 Tauri 应用时**：8 步流程每步信什么、高频坑速查、卡住的三级递进 |
| [`docs/AI自进化飞轮.md`](docs/AI自进化飞轮.md) | **要动"经验 / 指纹 / 技能怎么长出来"这条链路时** |
| [`docs/任务书规范.md`](docs/任务书规范.md) | **改 `src/autoport.cj` 的任务书时**（27 个必备小节与触发条件） |
| [`docs/经验入库规则.md`](docs/经验入库规则.md) | **改 `pitfalls.md` / 指纹库 / 规则库之前** |
| [`AGENTS.md`](AGENTS.md) | **改代码前必读**：门禁、架构契约、编码规范、踩坑检索式 |
| [`docs/踩坑清单.md`](docs/踩坑清单.md) | **遇到报错原文/具体症状时按需查**：304 条踩坑，不进提示词 |
| [`CHANGELOG.md`](CHANGELOG.md) | 每个版本做了什么（现象 → 根因 → 处置，含实测证据） |
| [`docs/进度记录.md`](docs/进度记录.md) · [`docs/会话交接.md`](docs/会话交接.md) | 每轮做了什么 / 验证到什么程度；换会话、换机器怎么接 |
| [`docs/需求追踪.md`](docs/需求追踪.md) · [`docs/实施路线图.md`](docs/实施路线图.md) | 功能与质量目标追踪矩阵；阶段任务与出口判据 |
| [`docs/设计决策记录.md`](docs/设计决策记录.md) | ADR：D-001~D-021（方向、签名边界、A4 口径等） |
| [`docs/自动签名实战复盘.md`](docs/自动签名实战复盘.md) · [`docs/开发环境.md`](docs/开发环境.md) | 自动签名排障；环境变量表与按报错原文索引的排查表 |
| [`docs/集成cjh.md`](docs/集成cjh.md) · [`docs/上游回馈-cjh.md`](docs/上游回馈-cjh.md) | cjh 集成协议；发现的上游缺口与建议 |
| [`skills/t2h-ohos-port/`](skills/t2h-ohos-port/SKILL.md) | 给 agent 的移植技能（含 `references/` 签名配方与踩坑指纹） |
| [`docs/ui-mockup.html`](docs/ui-mockup.html) | 界面效果图（浏览器直接打开；显式标注"示意"） |

---

## 🗺 路线图

当前已完成从扫描到真机验证的全链路（P0–P8），并在多个真实 Tauri 应用上完成鸿蒙真机验证。
后续方向：Linux 侧流水线复跑、规则库与指纹库持续扩充、`targets/ohos` 真机验证等——详见
[`docs/实施路线图.md`](docs/实施路线图.md) 与 [`docs/需求追踪.md`](docs/需求追踪.md)。

---

## 🤝 参与贡献

欢迎 issue 与 PR，但请先读 [`CONTRIBUTING.md`](CONTRIBUTING.md)：**任何代码改动都要过六项门禁**，
bug 修复要"先写复现用例再修"，行为变更要给可观测证据，文档同批更新。
安全相关问题（密钥、证书口令、Token）请不要开公开 issue，见 [`SECURITY.md`](SECURITY.md)。

## 📄 许可

[MIT](./LICENSE) © 2026 yangyongzhen。上游依赖：[cj-tauri](https://atomgit.com/qq8864/cj-tauri)、
[cjh](https://atomgit.com/qq8864/cjh)（同为 MIT），仓颉语言与 stdx 见[官网](https://cangjie-lang.cn)。

