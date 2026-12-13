# 灵渠迁移台 · 单文件版（Windows，**只有一个 exe**）

> 这个目录里只有两个文件：`main.exe` 与这份说明。
> **没有 DLL、没有 `assets/`、没有 `vendor/`** —— 它们全在 exe 里：

| 原来随包的东西 | 现在在哪 |
|---|---|
| 仓颉运行时 / std / stdx（98 个 DLL） | 静态链接进 exe |
| `libcjtbridge.dll`（C 桥） | 编成静态归档 `libcjtbridge.a` 链进 exe |
| `WebView2Loader.dll` | 字节编进 C 桥，首次运行释放到 `%TEMP%\cj-tauri-loader\` 后按绝对路径加载 |
| `assets/`（页面 + 能力清单） | base64 编进 exe，装配期由 `LingquAssetResolver` 解码 |
| `vendor/cjh/`（AI 引擎 + 3 个运行时 DLL） | 作为 **PE 资源**（RT_RCDATA）随行，首次运行释放到 `%LOCALAPPDATA%\lingqu\cjh` |

## ⚠ 先分清：这个 `main.exe` 是**界面**，不是命令行

**同一个名字 `main.exe` 有两种东西**，AI agent 与脚本最容易在这里踩坑（2026-12-13 cc-switch 迁移实测：
agent 对着这个 `main.exe` 跑 `resume --path .`，结果多开了一个界面窗口，还把回合卡死）：

| 你想做的事 | 用哪个 | 长什么样 |
|---|---|---|
| **打开灵渠界面** | 本目录的 `main.exe`（双击，**不带参数**） | 会弹窗口 |
| **跑迁移命令**（scan/build/hap/deploy/verify…） | `%LOCALAPPDATA%\lingqu\cjh\lingqu-cli.exe` | 只在终端打印，无窗口 |

```bash
# 命令行一律走 lingqu-cli.exe（本目录 main.exe 收到命令会直接退出，不再开窗）
%LOCALAPPDATA%\lingqu\cjh\lingqu-cli.exe resume --path <工程目录>
%LOCALAPPDATA%\lingqu\cjh\lingqu-cli.exe --help
```

从 0.39.226 起，本目录的 `main.exe` 有两道保护：① 收到 `--help`/`resume`/`scan` 这类命令行参数时
**打印指路并退出（exit 2），不建窗口**；② 同机已有灵渠在运行时，再次启动只会提示"已在运行（PID n）"后退出
（并行开多个界面需要显式设 `LINGQU_ALLOW_MULTI=1`）。

## 怎么用

双击 `main.exe` 即可（不需要 `run.bat`，也不需要任何环境变量）。

- **AI 面板**：`Ctrl+,` 打开设置 →「部署 / 拉起引擎」。首次会从 exe 里释放 cjh 到
  `%LOCALAPPDATA%\lingqu\cjh`（4 个文件，校验 SHA256 通过才执行），再 `cjh web --bind 127.0.0.1`。
- 日志：`%LOCALAPPDATA%\cj-tauri\logs\lingqu.log`；界面自检：运行目录下的 `.lingqu\ui-report.json`。
- 若杀软对"单文件自解压写盘"敏感，首次可能被拦一次，放行后即正常（这是单文件交付的通用现象）。

## 仍然需要外部工具的功能

| 功能 | 前提 |
|---|---|
| 交叉编译（⑤ 屏） | rustup + `aarch64-unknown-linux-ohos` + `NATIVE_OHOS_SDK` |
| HAP 装配 | DevEco Studio（`DEVECO_HOME`） |
| 签名体检 | `~/.ohos/config` 里的自动签名材料（免账号） |
| 真机部署（⑥ 屏） | 鸿蒙设备 + `hdc`（随 DevEco SDK） |

## 已知限制（如实）

- 未做代码签名，SmartScreen 可能提示"未知发布者"。
- 只打 windows-x64。
- ⑥ 屏的「功能清单 / 可用率」现已接真数据（`t2h:verify`），但其中两项需要先跑一次「交叉编译」才算得出。
- 打包脚本：`packaging/pack-win-single-full.sh`（机制照抄 `cj-tauri/scripts/pack-win-single.sh`）。
