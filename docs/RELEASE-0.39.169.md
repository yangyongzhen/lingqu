# 灵渠迁移台 v0.39.169 · Windows x64 单文件版

> 发布日：2026-12-04 · 提交：`0187dda` · 单文件：`main.exe` **38,767,104 字节**（解压后）· 压缩包 **14,279,419 字节**

## 这是什么

**Tauri 应用 → 鸿蒙 PC（HarmonyOS NEXT / OpenHarmony）的 AI 迁移工具**。
一个 exe 打开就是迁移台：扫描 / 依赖矩阵 / 规则改造 / 交叉编译 / HAP 装配 / 自动签名 / 真机部署 / 验证报告，
外加内置 AI 引擎（cjh）按任务书自己动手迁移。

## 这个包为什么只有一个 exe

| 原来随包的东西 | 现在在哪 |
|---|---|
| 仓颉运行时 / std / stdx（98 个 DLL） | 静态链接进 exe |
| `libcjtbridge.dll`（C 桥） | 编成静态归档链进 exe |
| `WebView2Loader.dll` | 字节编进 C 桥，首次运行释放到 `%TEMP%\cj-tauri-loader\` |
| `assets/`（页面 + 能力清单 + 技能） | base64 编进 exe |
| `vendor/cjh/`（AI 引擎 + 运行时 DLL） | PE 资源随行，首次运行释放到 `%LOCALAPPDATA%\lingqu\cjh` |

**运行前提**：Windows 10/11 x64 + WebView2 运行时（Win11 自带）。

## 校验

```
SHA256(main.exe)  3815d4327d6055ff5a73568ae9e7ae7ca9b0395496537a8f5080382153ea5057
SHA256(zip)       bc67b2879f45333d6f8f503ea8c59b230f0bf766f48705de3e8430773f8296f4
```

```bash
sha256sum -c <<'EOF'
3815d4327d6055ff5a73568ae9e7ae7ca9b0395496537a8f5080382153ea5057  main.exe
EOF
```

## 本版做了什么（0.39.169）

1. **修掉 `t2h:report` 的必崩**：中文 note 被按字节截断在 160 处会切开 UTF-8 续字节 ⇒
   `Invalid utf8 byte sequence`。新增 `clipAtUtf8Boundary`（切点回退到字符首字节）+ 3 条单测。
2. **交付前复核 A1–A5**（`docs/需求追踪.md` §七）：5 个真实应用各有 signed HAP + 真机装启 + verify + report 8/8；
   移植验收 **100% / 85% / 83% / 83% / 100%**（均值 90%）；人工介入 1.6 处/应用。
3. **A2 人工基线 5 份**（`samples/baselines/`，方法见该目录 README）：C2 发现置信度 **83.3%–99.3%**。
4. **新增 `docs/评测报告.md`**（T7-4/T7-5）：B3 实测、B2 历史观测 n=1、**B0/B1 明确标未测**。
5. **口径更正**：本工具自身跑鸿蒙 PC **不是交付目标**（重心是把 Tauri→鸿蒙 的迁移能力打磨好）。
6. 界面首次实跑复验（`LINGQU_UI_PROBE`）：⑤ 构建 `matched=447`、⑥ 验证 **83%**、⑦ 报告 **8/8 · 83%**，与落档逐项一致。

## 怎么用

解压后双击 `main.exe`（**不要**只把 exe 拷到别处——首启会在 `%LOCALAPPDATA%\lingqu` 下释放引擎与加载器）。

1. ① 项目与环境 → 选工程，先跑一次「体检」（8 项全绿再开工）；
2. ② 迁移画像 / ③ 依赖树 → 看清单、覆盖率 C1/C2、不可用依赖的替代建议；
3. ④ 改造执行 → 17 条规则（幂等、可回滚、人工决策留痕）；
4. ⑤ 构建打包 → 交叉编译 + 前端指纹闸 → HAP 装配 → 签名；
5. ⑥ 真机验证 → hdc 装机 / 拉起 / hilog / 采证 → 可用率；
6. ⑦ 报告 → 三段式（做了什么 / 没做什么 / 需要你做什么）+ 风险分级 + 5 样本矩阵。

命令行等价入口：`lingqu-cli <scan|deps|port|build|hap|sign|deploy|verify|report|autoport>`。

## 已知限制（如实）

- **HuLa**：只跑到登录页（登录后的 `home` 窗口 = 鸿蒙多窗口未打通）；`app_config_dir` / `tauri-plugin-opener` /
  `tauri-plugin-clipboard-manager` 三处在鸿蒙侧无落地实现。
- **剪贴板自动采集**在鸿蒙三方应用做不了（声明 `READ_PASTEBOARD` 会被拒装 `9568289`），只能做降级。
- 扫描器对 `dirs::data_dir` / `rfd::` / 少数事件名**漏识别**（已登记待补，C2 因而不满 100%）。
- **B0 纯人工 / B1 纯规则脚本没有对照计时**，`docs/评测报告.md` 里只给设计与判据，不给"提效 N 倍"。
- 若 360 等安全软件拦截新 exe（报"拒绝访问"），请把程序目录加入信任区——这是机器策略，不是程序缺陷。

## 许可

仓库 MIT（见 `LICENSE`）。上游依赖：cj-tauri / cjh 均为 MIT；移植样本各自沿用上游协议
（如 [qq8864/hula-ohos](https://atomgit.com/qq8864/hula-ohos) 为 Apache-2.0）。
