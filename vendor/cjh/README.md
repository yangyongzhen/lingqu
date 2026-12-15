# vendor/cjh —— 内置 AI 引擎

灵渠的 AI 能力全部来自 [cjh](https://atomgit.com/qq8864/cjh)（仓颉实现的 Coding Agent Harness）。
这里放一份**可直接运行的 cjh 产物**，让仓库开箱即用，不必先让使用者自己去下载编译。

## 版本与形态（两个平台）

| 平台 | 目录 | 产物形态 | 说明 |
|---|---|---|---|
| Windows x64 | `win-x64/` | `cjh.exe` + 4 个同目录 DLL | cjh 版本 **v1.6.29**（取自官方单 exe 包 `cjh-v1.6.29-windows-x64.zip`，包内即 `cjh-windows-x64.exe`；这一版官方**没有** selfcontained 包，随行 DLL 沿用 1.6.25 那套），实测 `--version` → `cjh v1.6.29` |
| Linux x64 | `linux-x64/` | 单个 `cjh` | 静态链接，**没有随行 DLL**（形态与 Windows 不同，这是 cjh 官方分发形态决定的）；v1.6.29（`cjh-v1.6.29-linux-x64.tar.gz`），`--version` 实测 `cjh v1.6.29` |

来源与核对：AtomGit release [`v1.6.29`](https://atomgit.com/qq8864/cjh/releases/tag/v1.6.29)，
包哈希与官方 release 附件 digest 逐项一致
（windows zip `661f496e…`、包内 exe `21541ad5…`、linux tar.gz `40528d25…`、包内 `cjh-linux-x64` `fb41fd9f…`），解包后六个文件再逐个记进本仓清单。

> **1.6.29 是「工具 schema loadout / 执行纪律 / bash 管道错误」修复版**（上游 release 标题原文）。
> 与 1.6.27 相比**只换了双平台二进制**（4 个随行 DLL 逐字节未变，SDK 仍是 1.2.1）；
> 注意这一版官方只发单 exe 包，灌入时要把新 exe 与现有 4 个 DLL 拼进同一个源目录再喂 `vendor-cjh.sh`。
> 1.6.27 说明：**后台任务生命周期兜底**——#20 `ContinuationPolicy.needsContinuation` 增
> `hasUnfinishedBgTask` 判据（`bash_start` 后未收割后台任务时强制续跑），#21 `shutdownBackgroundTasks`
> 先 `harvestAll` 再 `killAll`（无头 `--mode json` 下已完成的任务不再被误杀成"被取消"）。
> 1.6.26 说明：v1.6.4 二进制因仓颉 SDK 1.2.0 缺陷**执行即崩溃**，1.6.25 改用 SDK 1.2.1 + stdx 1.2.1.1
> 重新构建双平台；与 1.6.24 相比**随行 DLL 也换了**（`libcangjie-runtime.dll` / `libboundscheck.dll`
> 由 SDK 换版带出来，openssl 两件仍未变），所以 1.6.25 那次必须**整套灌**（`--source ...-selfcontained.zip`）。

Windows 那四个 DLL 是**按名字 `dlopen`/`LoadLibrary` 加载**的，不在导入表里，缺一个的症状很隐蔽：

```
TlsException: Can not load openssl library or function …
```

也就是「窗口照起、`http://` 照通，**只有 https（LLM 调用）全灭**」。
所以 `.gitignore` 里对它们做了例外（模板的 `*.dll` 规则会把它们一起忽略）。

| 文件 | 大小 | 作用 |
|---|---|---|
| `cjh.exe` | 14.5 MB | 引擎本体，`cjh web --port 8765 --bind 127.0.0.1` |
| `libboundscheck.dll` | 44 KB | 边界检查运行时（1.6.5 起随行；不在导入表里，静态链） |
| `libcangjie-runtime.dll` | 1.3 MB | 仓颉运行时（**1.6.25 随 SDK 1.2.1 换过**，与 1.6.24 那份不同字节） |
| `libssl-3-x64.dll` | 1.2 MB | TLS（按名字加载，必须与 exe 同目录） |
| `libcrypto-3-x64.dll` | 6.3 MB | 同上 |

## 校验

应用侧**不会**静默使用来路不明的二进制：`src/cjh_host.cj` 内置了每个文件的 SHA256 常量，
启动/部署时逐个比对，**验不过就绝不解包也不执行**（这份二进制能跑 shell、能读写工作区，
必须防同名替换）。`t2h:env` 也会把它作为一项体检项报出来。

手工核对（**在清单所在目录里跑**，清单里的路径是相对 `vendor/cjh` 的）：

```bash
cd vendor/cjh && sha256sum -c SHA256SUMS
```

## 更新这份产物

```bash
# Windows 产物（exe + 4 DLL）：直接喂 cjh 仓 dist/ 下的官方发布包即可
# 1.6.25 起建议用 selfcontained 包——随行 DLL 也随 SDK 换版
./tools/vendor-cjh.sh --source <cjh>/dist/cjh-v1.6.27-windows-x64-selfcontained.zip --platform win-x64

# Linux 产物（单个 cjh）
./tools/vendor-cjh.sh --source <cjh>/dist/cjh-v1.6.27-linux-x64.tar.gz --platform linux-x64
```

`--source` 收**目录或归档**（`.zip` / `.tar.gz`）；归档里的 `cjh-windows-x64.exe` / `cjh-linux-x64`
会自动改名成 `cjh.exe` / `cjh`，不必手工解包改名。

灌入后**必须同步 `src/cjh_host.cj` 里的 SHA256 常量**（Windows 5 个、Linux 1 个），
否则启动时会报「vendor SHA256 不符」。这是设计如此。

> ⚠️ 升版时最容易漏的两处：**版本串相同不代表字节相同**（同一 tag 重新构建也会变），
> 所以换算据的唯一依据是 `sha256sum` 与官方清单，不是 `--version`；
> 另外 `libcangjie-runtime.dll` 这类**随行库也会跟着换**（1.6.18 → 1.6.23 就变了），
> 只换 `cjh.exe` 会让整套清单对不上。
>
> **1.6.24 起多一条判据**：官方同时发两个 Windows 包——单 exe 包（`-windows-x64.zip`）与
> 自包含包（`-selfcontained.zip`，多 4 个 DLL）。拿到的是单 exe 包时**不要凭猜**决定 DLL 换不换，
> 按「导入表 + 实跑」判：`llvm-objdump -p <exe> | grep -i 'DLL Name'` 看哪些是 PE 依赖、
> 再把 DLL 挪走跑 `--version`（能跑 ⇒ 静态链、不需要），最后 `--mock` 走一遍全链。
> 判断依据要写进 `src/cjh_host.cj` 的注释，否则下一个人只能重新猜一遍。
>
> **1.6.25 直接取 selfcontained 包**：这版是 SDK 1.2.1 重打，`libcangjie-runtime` / `libboundscheck`
> 都变了（见上表），单 exe 包配旧 DLL 会把两代运行时混在一起——这正是「换台机器崩」的形态。

## 路径解析顺序（见 `src/cjh_host.cj` 的 `cjhBinPath()`）

1. `LINGQU_CJH` 环境变量
2. 已部署目录（Windows `%LOCALAPPDATA%\lingqu\cjh`；Linux `$HOME/.local/share/lingqu/cjh`）—— **也要过 SHA256**
3. 仓内 `vendor/cjh/<平台>/`（**要过 SHA256**）
4. 全都没有 → 如实报「引擎缺失」，AI 面板不可用但其余功能照常（手动模式）

## 为什么不直接内嵌进单个 exe

框架 `docs/单文件包内嵌 cjh 方案.md` 给了结论：能，但形态是「一个 exe + 首次运行释放几个文件」——
卡点不在 cjh 代码，而在仓颉运行时的 TLS 加载器**按名字 dlopen openssl**，静态链接吃不掉。
那属于打包阶段（P2）的工作，骨架阶段先用目录式随包，最稳。
