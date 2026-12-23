# 接入华为鸿蒙开发者知识库（MCP）

> 用途：让 cjh（以及任何支持 MCP 的客户端）在迁移时**直接查官方文档**，而不是靠模型记忆猜 API / 猜 SysCap / 猜权限。
> 这份文件是"怎么接 + 怎么验 + 有哪些坑"，配一次长期受用。

## 1. 配置（HTTP 型 MCP，无需本地进程）

写进 cjh 的 `~/.cjh/settings.json`（Windows：`%USERPROFILE%\.cjh\settings.json`）：

```json
{
  "mcpServers": {
    "harmonyos_developer_knowledge": {
      "url": "https://connect-api.cloud.huawei.com/api/developerknowledge/mcp",
      "type": "http"
    }
  }
}
```

要点：

- **改前先备份**：`cp ~/.cjh/settings.json ~/.cjh/settings.json.bak-before-mcp`。
  别用 PowerShell 的 `ConvertTo-Json` 回写（会重排键、可能破坏别的字段）；用编辑器改或脚本读-改-写。
- **API Key 不在这个文件里**（在 `~/.cjh/auth.json`），改 `settings.json` 不会丢密钥。
- 其它客户端（Claude Desktop / Cursor / 自研 agent）把同一段 `mcpServers` 放进各自的配置即可，字段名一致。

## 2. 生效时机（最容易误判的一条）

cjh 是在**会话创建时**加载 MCP（`loadMcpServers` 随 session spawn 跑），所以：

- 改完配置**不会热生效** ⇒ 开**新会话**，或重启引擎；
- `GET /api/mcp` 在**没有会话**时回 `connected: false` 是**正常的**，不代表失败（见 AGENTS §4-181）；
- 真正判据是**会话里 agent 有没有调到知识库工具**（tool_calls 里出现该 server 的工具名），
  或者端点协议级直连握手成功（`initialize` 返回 200 + `tools/list` 有内容）。

## 3. 连通性自检（30 秒）

```bash
curl -s -m 8 -X POST -H 'Content-Type: application/json' \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"probe","version":"1"}}}' \
  https://connect-api.cloud.huawei.com/api/developerknowledge/mcp
# 期望：HTTP 200 + JSON（serverInfo / capabilities）
```

## 4. 什么时候该查它

| 场景 | 典型问题 |
|---|---|
| 不确定某 API 在鸿蒙侧有没有、叫什么 | `@ohos.*` 模块名、SysCap 门槛、`canIUse` 判断 |
| 权限 / 安装被拒 | `ohos.permission.*` 是 `system_grant` 还是 `user_grant`；声明后被拒装（如 `9568289`） |
| ArkTS 与 Rust 互操作 | napi-ohos 导出形态、`@Interop`、ArkWeb 与原生 UI 混合布局 |
| 配置项 | `module.json5` / `app.json5` 字段、`deviceTypes`、`compileSdkVersion` |

> 注意：**文档与真机不一致时以真机为准**（AGENTS §4-190 的教训：`READ_PASTEBOARD` 文档标 `user_grant`，
> 真机实测声明即拒装）。知识库用来**缩小搜索范围**，不替代真机验证。

## 5. 与技能的配合

- 技能里的 `references/*.md` 是**我们踩坑后沉淀的判据**（现象→根因→处置），知识库是**官方口径**；
  两者冲突时：先按官方口径找方向，再用技能里的判据落地，最后以真机结果为准。
- 迁移时若知识库与实测冲突，按 `lingqu-cli notes` 把结论落档（供飞轮沉淀），别只在会话里说。

## 6. 把「采用的文档 ↔ 补丁」落档（#36，事实层）

上游升级后要判断一段鸿蒙补丁还要不要保留：只看到"检索过文档"没法确认当时是哪条 API 限制导致这处改动。
所以**检索结果真的影响了改动**（某条 API 限制 → 某处补丁 / 决定不改）时，立刻用 `lingqu-cli refs` 记一条，
落在 `.lingqu/refs/<工程>.json`（schema `lingqu/refs/v1`）：

```bash
cat > .lingqu/ref-in.json <<'EOF'
{
  "docId": "<searchDocuments 结果的 parent>",
  "docTitle": "<文档标题>",
  "docUrl": "<原文链接>",
  "api": "<适用 API / 权限名>",
  "files": ["<受影响的文件>"],
  "patch": "<补丁位置：规则号或 文件:行>",
  "quote": "<从 getDocumentsById 原文摘的句子>",
  "adopted": true,
  "verifyRef": ".lingqu/verify/<工程>.json#<项 id>",
  "note": "<备注>"
}
EOF
lingqu-cli refs --action append --path . --body-file .lingqu/ref-in.json
```

- **中文内容走文件**（§4-119）；`docId` 必填，`adopted` 缺省为 true。
- **检索了但未采用**的结果也记一条并写 `"adopted": false`（单独标明，不混进采用）。
- 这一步**不需要再发起一次模型调用**：现场顺手把已知字段落盘即可。
- 复查一条补丁：`lingqu-cli refs --action review --path . --patch <规则号或文件>`
  → 直接返回文档原文摘录（`quote`）与后续设备验证记录（从 `.lingqu/verify/<工程>.json` 匹配并标出判定/证据）；
  没匹配就如实说没有（未验证 ≠ 通过）。
