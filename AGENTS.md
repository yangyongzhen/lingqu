# 灵渠迁移台 · 项目开发规范（AGENTS.md）

> 本文件是本项目的**开发契约**：人类开发者与 AI 助手共同遵守，由 agent 自动加载注入。
> **改代码前先读 §1 门禁与 §2 架构契约。**
> **踩坑清单正文已迁到 `docs/踩坑清单.md`（§4 只留索引 + 必查 12 条）——按需查，别整份读。**
> 适用版本：**0.39.239**（2026-12-21），与 `CHANGELOG.md` 同步维护。
> 当前进度见 `docs/进度记录.md`；**阶段任务与技术验收判据见 `docs/实施路线图.md`**；
> 换机器/换会话先读 `docs/会话交接.md`；需求落地状态见 `docs/需求追踪.md`；决策与理由见 `docs/设计决策记录.md`；
> **改任务书先读 `docs/任务书规范.md`**（27 个必备小节与触发条件），改认知层先读 `docs/经验入库规则.md`。

---

## 0. 项目定位

**Tauri 应用 → 鸿蒙 PC 的开箱即用一站式 AI 迁移台**。三层技术栈：

| 层 | 用什么 | 说明 |
|---|---|---|
| 外壳 / UI | **cj-tauri**（仓颉 + 系统 WebView） | 窗口、IPC、资产、能力清单、打包；桌面 = WebView2，鸿蒙 = ArkWeb |
| AI 引擎 | **cjh**（仓颉 Coding Agent Harness，进程外 web 模式） | 迁移工具链的规划/诊断/改码，走 `127.0.0.1:8765` 的 REST + WS |
| 迁移引擎 | 仓颉主导 + 外部工具编排 | 扫描 / 规则改造 / 交叉编译 / HAP / hdc 部署 / 证据采集 |

**最终验收**（课题原文，见 `docs/需求.md`）：5 个真实 Tauri 应用迁移验证、迁移分析覆盖率 100%、
单应用平均人工介入 ≤ 5 处、鸿蒙电脑上核心功能可用率 ≥ 80%、工具开源并提供迁移指南。

### 0.1 方向的定盘星：**cjh 是执行者，工具是它的手，人只在它主动要求时介入**（ADR D-015）

> **这一节是方向，不是建议。动任何东西之前先读它，做完再拿它对一遍。**
> 一句话：**干移植的是内置的 agent（cjh），不是我们的代码、也不是人。**

四个角色，别串位：

| 谁 | 是什么 | 干什么 |
|---|---|---|
| **执行者** | **cjh**（内置 agent，`127.0.0.1:8765`） | 分析、改码、重跑、判断下一步。它是干活的，**不是"失败后给建议的顾问"** |
| **手** | `t2h:*` 命令 / `lingqu-cli` / `.lingqu/` 落档 | agent 的器官。我们的职责是**把器官递到它手上并保证能用**：绝对路径、技能、工程上下文、工作区、轮次预算 |
| **人** | 使用者 | 只在 agent **主动要求**时介入（要拍板的取舍、平台限制登记、真机操作）。"单应用人工介入 ≤5 处"是**验收指标**，所以要尽量少让人点 |
| **我们（灵渠）** | 这个应用 | 只做三件事：**眼睛**（读落档做进度与停滞观测）、**手刹**（预算 / 停滞 / 一键停止）、**记录员**（人工介入次数 = A3） |

判据：**落档说了算**。agent 说"迁好了"不算，`.lingqu/<步骤>/<工程>.json` 写着通过才算。

**🚩 反例清单——看到就说明做反了，立刻停手**

- 做成"每一步一个人点按钮"的向导；让人手动跑命令再点下一步；
- 把 AI 的输出只当解释/建议，动作却由我们的代码或人来做；
- 失败时只把现场发给 AI 要一段建议，却不让它接着动手；
- 我们替 agent 决定"这一步该怎么修"（那是抢它的活）；
- 以"安全"为名，把**本该由 agent 动手**的操作锁成只能人点——注意区分：
  `cliRunAllowed` 限制的是「**界面代它执行**」，**不是**限制 agent 通过 bash 自己干。

**依赖关系（这条决定优先级）**：这条方向能不能落地，取决于 **cjh 的能力**——
器官不通，界面再漂亮也只是让人多戳几下（缺口清单见 `docs/上游回馈-cjh.md`）。

- 主路径：`t2h:autoport_*`（准备现场 → 交任务书 → 盯落档 → 停滞/预算时叫人）
- 兜底与工具：`t2h:migrate`（确定性流程，无 AI 也能跑，同时是 agent 的一只手）

---

## 1. 交付门禁（唯一交付凭证）

**任何代码变更交付前必须满足：**

1. `./scripts/test.sh`（Linux/macOS/Git-Bash）或 `scripts\test.bat`（Windows）**全绿**。**六项门禁**（五道构建/测试闸 + 页面脚本语法闸）缺一不可：
   - ① 业务包 `cjpm build` —— **零警告**（unused 变量/导入、deprecated 一律清零，禁止"先交付后清理"）
   - ② 业务包 `cjpm test` —— `FAILED: 0`、`ERROR: 0`
   - ③ `cj-tauri check` —— 清单校验 + 骨架漂移 + **能力三方比对**（声明 × 插件自述 × 实际装配）
   - ③b 页面脚本语法 —— 抽出 `assets/ui/index.html` 的 `<script>` 块逐个 `node --check`
   - ④ `targets/desktop` 的 `cjpm build` —— 骨架侧也要编得过且零警告
   - ⑤ `cli/` 的 `cjpm build` —— AI 用的命令行入口也要编得过且零警告（AI 接入第 3 步）
   - **①②④⑤ 的"零警告"是硬判据，且必须看得到明细**：`warning: N` 只报条数的检查等于没检查
     （0.39.0 实测栽过：删了调用方留下的 unused 私有函数，门禁只报「2 条」，无从定位）。
     改了函数签名/删了函数/换了实现，**必须回头查旧调用方**——原来的辅助函数、导入、常量会立刻变 unused。
2. **新增行为必须有对应测试**：新增纯函数 → 至少覆盖主路径 + 错误路径 + 一个边界；
   bug 修复 → **先写复现该 bug 的用例（红）再修（绿）**。
3. **行为变更必须给可观测证据**：日志行、命令返回值、窗口标题、进程/端口状态。
   禁止「先交付后补证据」。
4. **跑不起来就如实说明**（含「哪些平台未验证」），禁止把未验证说成通过。
5. 涉及 WebView2 / cjh 进程 / 真机部署的部分，**单元测试不造假绿**——这类以实机为准，
   并在 `docs/进度记录.md` 写清「验证到什么程度、证据是什么」。
6. **界面改动要能被自动断言**：用 `t2h:ui_report` 回投版面指标（视口 / grid 列宽 / 当前屏 /
   设置面板状态 / 模型条数 / JS 错误数），需要整段流程时置 `LINGQU_UI_PROBE=1` 让页面自跑序列。
   产物落 `.lingqu/ui-report.{json,log}`（已 gitignore）。**没有视觉也要能证明版面对**。

---

## 2. 架构契约（改哪里、怎么改）

### 2.1 三层职责，别混

```
cj-tauri.toml          应用清单——单一真相（id / 窗口 / 资产 / 能力目录）
   ↓ cj-tauri sync（派生，勿手改）
targets/desktop/       桌面 launcher    ┐
targets/ohos/          鸿蒙 HAP 工程    ┘ 都是外壳，只调 lingqu.build()
   ↓ 以 path 依赖引用
src/ + assets/         业务包：一份业务代码，两端各编各的产物
```

- `targets/` **整个目录是派生品**（`.gitignore` 已忽略，含本机绝对路径）。手改会被 `check` 判漂移并被下次 sync 覆盖。
- 要改窗口标题/尺寸/资产/能力目录 → 改 `cj-tauri.toml`，然后 `cj-tauri sync`。
- 要改业务逻辑 → 改 `src/`；要改界面 → 改 `assets/ui/`。

### 2.2 新增命令必须三处联动（漏一处就是运行期报错）

1. `src/main.cj` 的 `build()` 里 `app.register("t2h:xxx", XxxCommand())`
2. `assets/capabilities/default.json` 的 `commands` 里放行 `t2h:xxx`
3. `assets/ui/index.html` 里 `tauri.invoke('t2h:xxx', {...})`

漏 ① → `command not registered`；漏 ② → `command not allowed`；漏 ③ → 界面没入口。
`cj-tauri check` 的三方比对该报这一条——**它是门禁，不是建议**。

### 2.3 cjh 引擎托管的语义（`src/cjh_host.cj`，移植自 cj-tauri `examples/ai-chat`）

| 契约 | 内容 |
|---|---|
| 就绪判据 | 只有一条：`GET /api/health` 收到 200。没有"看着像起来了"这种模糊态 |
| 复用优先 | 8765 上已有 cjh（可能是用户自己的）就复用，**不抢不杀**，退出时也不动它 |
| 收尾归属 | 只有本应用拉起的（`gCjhOwned=true`）才在退出时终止 |
| 拉起方式 | **有隐藏控制台时继承拉起、否则 `launchHidden()`**（0.39.40）：本应用是 GUI 子系统，`std.process.launch` 会给子进程**新配**一个黑窗口；但先用 `win_console.ensureHiddenConsole()` 给自己分一个**看不见的** console 之后，继承它反而让 cjh 及其 bash/find/lingqu-cli 全都不再弹窗。规则：`ensureHiddenConsole()` 成功 → `std.process.launch`（继承）；失败 → 回落 `launchHidden`（DETACHED，绝不顶出可见窗口）。两种句柄由 `CjhHandle` 收口 |
| 绑定地址 | 自己拉起的一律 `--bind 127.0.0.1`（cjh 默认绑 `0.0.0.0` 且默认无鉴权） |
| 就绪等待 | 100ms × 10s；超时**不算成功**，只是留着进程等重试 |
| 二进制校验 | vendor 目录 4 个文件逐个 SHA256；**验不过绝不解包也不执行** |
| 退出收尾 | 守护线程 `waitForExit()` 后收；`t2h:quit` 先收再退；收 5 轮以覆盖"秒关窗口"的抢跑 |

改动这一块之前先读 `docs/设计决策记录.md` 的 D-003 / D-004，别把语义改薄。

---

## 3. 编码规范

- **仓颉**：`cjpm build` 零警告是硬要求。未使用的形参写成 `_`（`handle(_: String, _: JsonObject, _: IpcContext)`），
  不要靠 `-Woff` 掩盖。
- **测试文件**命名必须以 `*_test.cj` 结尾（发布构建会排除它），放 `src/tests/`，包名 `lingqu.tests`。
- **只测纯函数**：进程、网络、WebView2、真机部署不在单测里模拟（见 §1 第 5 条）。
- **脚本一律 bash 为准**（跨平台一份实现）：`scripts/*.sh` 是功能本体，`*.bat` 只做「找 bash 再委托」。
  理由与教训见 ADR **D-012**：`.ps1` 有三大坑（无 BOM 按 GBK 解码、`2>&1` 把 stderr 变成
  ErrorRecord 后在 EAP=Stop 下炸且报错文案误导、`Set-Content` 给 `.cj`/`.toml` 加 BOM），
  且 Windows 专用不利于后续 Linux 接续。**不要再新增 `.ps1`**。
- **`.bat` 必须纯 ASCII**（cmd 按 OEM 代码页读）；**`.sh` 必须 LF**（由 `.gitattributes` 保证，
  否则 Linux 上撞 `/usr/bin/env: 'bash\r'`）。
- **禁止用 shell 做文本改写源码**（`Get-Content | Set-Content`）：PS 5.1 会按 GBK 误解码无 BOM 的
  UTF-8 文件（中文成乱码），并给文件加 BOM（`.cj`/`.toml` 都不该有）。改源码用编辑器/工具的
  精确替换能力，改完 `git diff` 复核。
- **临时调试脚本别留在仓里**：`scripts/.dbg*.ps1` 会被 `git add -A` 带进去。
- **提交信息里别用 `\"` 转义**：PowerShell 双引号串会把命令拆坏。多行/含引号的提交信息写进文件再 `git commit -F`。
- 仓颉细节坑（从 cjh / cj-tauri 继承，供参考）：`Directory.walk` **非递归**；
  `StringBuilder.append(Byte)` 按十进制整数输出；块注释内禁写 `/*` 序列；零参 lambda 写 `{ => }`。

---

## 4. 已踩坑清单（**按需查，全文不在本文件**）

> 全表在 **[`docs/踩坑清单.md`](docs/踩坑清单.md)**：**304 条**（编号 1…304，含 `210b`/`217b` 后缀条目与
> 迁移时改号的 285–289），一张表按编号升序，每条 = 现象 → 根因 → 处置 → 判据。
> **编号不变**：代码注释、CHANGELOG、`docs/进度记录.md`、技能里的 `§4-xxx` / `AGENTS §4-xxx` 一律指那份文件的同号条目。
> **别通读**：它约 260 KB（曾整段注入每次会话的提示词，占本契约 94%，纯浪费）。**遇到具体报错再查**。
> 签名那一族的完整复盘（现象→根因→排查→处置、复跑手册）另见 **`docs/自动签名实战复盘.md`**，比清单更细。

### 4.1 定位一条坑

| 手里有什么 | 怎么做 |
|---|---|
| 编号 | `grep -nE '^\| *233 *\|' docs/踩坑清单.md` |
| 报错原文 | `grep -n "0xC0000139" docs/踩坑清单.md` |
| 只记得症状族 | `docs/踩坑清单.md` 开头的「主题检索」表（工具链 / 交叉编译依赖 / 真机 / 签名 / 落档判据 / 界面探针 / 路径编码 / 规则指纹） |

### 4.2 必查 12 条（按全仓引用次数排序，动代码前先过一遍）

| 编号 | 一句话 | 被引用 |
|---|---|---|
| §4-63 | 「没跑过 / 跑了没过 / 跑了但没测到」是**三个**位，别用一个 Bool 或一个百分比表达；假绿比失败更坏 | 73 |
| §4-60 | `t2h:ui_report` 是**白名单**：新增字段必须前端 `reportUi` 与 `src/main.cj` 的 `o.put` **两处一起加**，否则静默丢弃 | 67 |
| §4-33 | 成对的路径/文件名（备份↔回滚、产出↔消费）**只能有一个构造点**，各拼一份迟早漂移 | 44 |
| §4-130 | 能力已有、**说明书没给** = agent 只能瞎摸；只写在技能里等于没沉淀，任务书必须有独立一节 | 42 |
| §4-136 | 判据不许有**默认真值**（`? : true`、`exists` 就算过）；"跑了但没测到"必须记 `unknown` 而不是 pass | 39 |
| §4-119 | Windows 上仓颉接不了**非 ASCII argv**：可能是中文的内容一律走文件（`--body <文件>`），别塞参数 | 36 |
| §4-210 | 门禁 ③ 偶发 `127` / `Access is denied` 多为安全软件拦进程创建，**先分清环境红与真失败**，别去改清单或业务代码 | 31 |
| §4-116 | 逐字节 `String.fromUtf8([b])` 遇到中文必抛：攒 `ArrayList<Byte>` 再整体解一次 | 29 |
| §4-94 | 界面上**任何看起来像数据的文字都必须绑定变量**；没有真实来源就显示"未扫描/—"，不许写死示例值 | 25 |
| §4-162 | 接系统 UI（文件框/分享/相机）验收必须跑到 `hap` 那一步：`.ets` **只有 hvigor 会审**，Rust 全绿证明不了什么 | 21 |
| §4-135 | agent 自己跑过的步骤，界面必须有**从落档回读**的通道（纯读盘、绝不重跑），否则"AI 说跑完了"与"界面一片空白"同时成立 | 21 |
| §4-38 | 路径类环境变量与配置值**存在才采用**，否则回落到推导值；过期值盖掉正确值是本仓反复踩的一族 | 20 |

> 引用次数是 2026-12-09 全仓（`*.md` + `*.cj`）统计的；顺序变了就重排，别凭印象挑。

### 4.3 加了新坑往哪放

按 **§5** 判层级：能确定性判定、不烧 agent 轮次的 → 规则 / 指纹；需要形态判断的 → 技能 `references/`；
agent **不主动查就必错**的 → 任务书；只有"人遇到了才想知道"的实现细节 → 追加到 `docs/踩坑清单.md` 末尾
（**续号，不改旧号**，否则全仓几百处引用一起失效）。

---

## 5. 经验沉淀的落位与文档同步

沉淀必须**按层级落位**，每层解决不同的失效方式：**规则层**（`R2-PORT-0xx`，可枚举的机械改造，别烧 agent 轮次）→ **指纹层**（`diagnose.cj` 的 `FP-0xx`，**只收能被报错原文唯一认出的**，泛串会污染匹配顺序、必须具体优先）→ **技能层**（`references/*.md`，需要判断的形态选择）→ **任务书层**（`buildAutoPortDirective`，agent **每轮必读**；§4-130：能力已有、说明书没给 = 它只能瞎摸）→ **飞轮层**（`t2h:notes` + `AI自进化飞轮.md`，留痕并记录"入库：FP-022"）。**判据**：① 不是每个经验都进指纹表——认不出唯一 marker 的（如 `Permission denied`）只能进技能与 AGENTS；② 只进技能等于没沉淀（§4-150：写在技能里 ≠ agent 读得到），凡是"agent 不主动查就必错"的知识，任务书必须有独立一节；③ 沉淀完的验收是**换一个工程重跑 autoport**，看它是否照着做，而不是"文档里写了"（0.39.108）

1. `CHANGELOG.md` —— 该版本做了什么（Keep a Changelog 风格，按 Added / Changed / Fixed 分组）
2. `docs/进度记录.md` —— 本轮做了什么、验证到什么程度、下一步
3. `docs/需求追踪.md` —— 涉及验收项时更新状态
4. `docs/会话交接.md` —— 会话结束/换机器时更新（元信息、未完成、怎么接）
5. 踩了新坑 → 进 `docs/踩坑清单.md`（续原编号）与 `docs/开发环境.md`
6. **对外门面**（`README.md` / `CONTRIBUTING.md` / `SECURITY.md`）——**能力、命令数、单测数、门禁数、验证样本数一变就要改**；
   README 里的数字不许留旧版（界面与 README 都不许出现"看起来像数据的假值"，同 §4-94 的口径）
7. **经验/指纹/技能这条链路的改动** → 同步 `docs/AI自进化飞轮.md`（结构、候选门槛、闸门位置一旦变就要写清）
8. **任务书层改动**（`src/autoport.cj` 的 `directiveClauses` / 小节文案 / 触发条件 / 预算常量）
   → 同步 [`docs/任务书规范.md`](docs/任务书规范.md) §3 清单与 §9 变更流程。
   **两端由单测钉住**（`src/tests/directive_spec_test.cj` 会读真实文档断言"每个小节都列到了"）——
   但"清单齐了"只保证小节在，**不保证 agent 照做**，行为验收要换工程重跑一轮（规范 §8）。

**提交信息**：`<type>(<scope>): <一句话>`，正文写「现象 → 根因 → 处置」，行为变更附证据。
type 用 `feat` / `fix` / `docs` / `refactor` / `test` / `chore`。

---

## 6. 版本与发版

- 版本号三处一致：`cjpm.toml` 的 `version`、`cj-tauri.toml` 的 `version`、`CHANGELOG.md` 的最新条目。
- 重大更新递增中间位（0.2.0 → 0.3.0），小修递增最后位（0.2.0 → 0.2.1）。
- 发版前：`./scripts/test.sh`（或 `scripts\test.bat`）全绿 → 更新 CHANGELOG（写清日期与验证范围）→ 打 tag。

---

## 7. 交付检查清单

- [ ] **方向自检（§0.1 / D-015）**：这轮改动让 **cjh 更能干活**了吗？还是又变成"人点按钮 / 我们替它做决定"？
      按反例清单逐条对一遍——方向错了，门禁全绿也是白干
- [ ] `./scripts/test.sh` 或 `scripts\test.bat` 全绿（六项门禁）
- [ ] 界面改动有 `t2h:ui_report` 的版面证据（或 `LINGQU_UI_PROBE=1` 序列）
- [ ] 新增纯函数有测试；bug 修复有复现用例
- [ ] 新增命令三处联动齐全（register × capabilities × UI）
- [ ] 行为变更有可观测证据（日志/返回值/窗口/进程状态）
- [ ] `CHANGELOG.md` + `docs/进度记录.md` 已更新
- [ ] 未验证的部分已在文档里如实标注
- [ ] `git status` 干净，提交信息符合 §5

---

## 8. 参考资源（卡住先来这里找，别猜）

**完整清单见 `docs/仓颉资源地址.md`；只列最常用的三条：**

| 资源 | 地址 / 位置 | 什么时候用 |
|---|---|---|
| **CangjieSkills**（仓颉官方知识库） | **https://atomgit.com/Cangjie-SIG/CangjieSkills** | **写仓颉卡在标准库 API 写法时，第一动作就是查它** |
| 仓颉官网 / API 文档 | https://cangjie-lang.cn/ · https://cangjie-lang.cn/api.html | 语法与标准库权威定义 |
| 仓颉中心仓（三方库） | https://pkg.cangjie-lang.cn/index | 找 `stdx` 能力或第三方依赖 |

CangjieSkills 查法（`--domain` 取 `language` / `std` / `stdx` / `tools` / `examples`）：

```bash
# 只写地址、不写本机路径——换机器/换环境时 clone 到哪都行
git clone https://atomgit.com/Cangjie-SIG/CangjieSkills.git
cd CangjieSkills
python scripts/search_docs.py --query "HashMap add" --domain std --max-results 1
python scripts/search_docs.py --query "string 切片" --domain language --view leaves
```

> 靠它避开过 `quote` 是关键字 / `HashMap` 用 `add` / 只有零参 `trimAscii()`（§4 第 20–22 条）——都是"按别的语言猜"猜出来的错。

上游框架仓（**只记远程地址，不记本机路径**——换环境时 clone 到任意目录并 `export CJ_TAURI_ROOT=<它>`
即可，`cjpm.toml` 里写的就是 `${CJ_TAURI_ROOT}`（0.13.1 起）；改这些仓之前先看它们自己的 AGENTS.md）：

| 仓 | 远程地址 | 说明 |
|---|---|---|
| cj-tauri | **https://atomgit.com/qq8864/cj-tauri** | 外壳/UI 框架；`examples/ai-chat` 是 cjh 托管的参照实现 |
| cjh | **https://atomgit.com/qq8864/cjh** | 内嵌 AI 引擎；WS 协议见 `src/web/protocol.cj`；集成指南见本仓 `docs/集成cjh.md` |

**上游回馈纪律**：用 cj-tauri / cjh 时发现**能力不满足、行为异常或有新坑**，别只在本地绕过——
到对应仓**提 issue**（现象 → 根因 → 复现/证据 → 建议），有通用修法的提 PR（见 `cj-tauri-contribute` skill）。
这也是课题"工具开源"验收的生态贡献证据。

**移植阻塞的 fork 先行策略**：tauri / openharmony-ability 的能力不满足（缺 API、行为缺陷、
真机专属问题）时**不要等上游**——在 https://github.com/yangyongzhen/tauri 或
https://github.com/yangyongzhen/openharmony-ability 下建分支先解决（`fix/<工程>-<问题>`，
commit 注明动机），用 patch rev 钉住继续推进，之后再整理成 PR 回上游。等上游 = 流水线停摆。
（实证：cc-switch 的 feat/open-harmony 分支、habit-tree 的 ability feat/0.3.0 patch）

鸿蒙侧工具与技能生态（P4/P5 构建·部署链与 skill 沉淀的直接相关方；gitcode 页面有反爬，
**访问不到时按 atomgit 同路径域名试**）：

| 仓 | 远程地址 | 说明 |
|---|---|---|
| **deveco-cli** | **https://atomgit.com/openharmony-sig/deveco-cli**（= gitcode.com/openharmony-sig/deveco-cli） | 集成 HarmonyOS 应用开发工具集（知识文档 + 精品 Skills，多智能体）。命令 `devecocli`：`devecocli build` 打 HAP、`devecocli run --device <serial>` 构建+安装+启动——habit-tree 真机部署链（P5）实际用它替代裸 hvigorw/hdc 序列 |
| **harmonyos-agent-skills** | **https://atomgit.com/HarmonyOS_Skills/harmonyos-agent-skills**（= gitcode 同名仓，MIT） | 官方 HarmonyOS 应用开发 skills 集合——与本项目 `skills/t2h-ohos-port`（Tauri→鸿蒙移植 skill）同生态；新 skill 沉淀时参考其组织形态，成熟后可回馈 |

换环境后：clone 上面两个仓，再 `CJ_TAURI_ROOT=<cj-tauri 目录> ./scripts/setup.sh`（只体检、不改文件）。

