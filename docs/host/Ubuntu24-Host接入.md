# Ubuntu 24 Host 接入配置

| 文档编号 | DOC-HOST-002 |
|---|---|
| 文档名称 | Ubuntu 24 Host 接入配置 |
| 版本 | v1.0.0 |
| 状态 | 评审中（R） |
| 密级 | 内部 |
| 作者 | zeek.zhao |
| 创建日期 | 2026-11-30 |
| 最后更新 | 2026-11-30 |
| 关联里程碑 | M11 |
| 评审人 | 自审 |
| 存放路径 | `docs/host/Ubuntu24-Host接入.md` |

> Ubuntu 侧由 Host 直接启动 MCP stdio 服务。`scripts/mcpctl.sh` 用于配置治理和导出，不托管 MCP 进程，也不要求 systemd 或 sudo。

## 1. 前置条件

- Ubuntu 24.04 LTS。
- Node.js、npm、Python 3（服务要求的最低版本见各服务文档）和联网安装依赖所需的 `curl`、`tar`、`sha256sum`。
- 仓库根目录存在；本地凭证文件 `mcp.config.json` 从模板生成，权限应为 `0600` 且不进入 Git。
- 首次启动前，运行 `scripts/mcpctl.sh bootstrap`。GitHub MCP 官方二进制由 `mcp-github/setup-github-mcp.sh` 下载并验证 SHA-256。

## 2. 初始化与导出

```bash
scripts/mcpctl.sh config-wizard
# 在本机编辑器中填写配置，不要把凭证放入命令行、shell 历史、日志或聊天
scripts/mcpctl.sh config-check
scripts/mcpctl.sh bootstrap
scripts/mcpctl.sh preflight
scripts/mcpctl.sh host-export "$HOME/.config/example-host/mcp.json"
```

导出文件只包含命令、参数和 `MCP_SUITE_CONFIG` 环境变量；不包含服务凭证。目标目录由调用者按所用 Host 的实际配置位置选择。Host 启动命令采用绝对路径，服务名按需登记到 Host 的 MCP 配置。

## 3. 示例命令结构

以下是结构示意，实际命令应以 `scripts/mcpctl.sh host-export` 输出为准；不要手工填入凭证。

```json
{
  "mcpServers": {
    "Gerrit": {
      "command": "/absolute/path/ai-mcp/mcp-gerrit/venv/bin/python",
      "args": ["/absolute/path/ai-mcp/mcp-gerrit/launcher.py"],
      "env": { "MCP_SUITE_CONFIG": "/absolute/path/ai-mcp/mcp.config.json" }
    },
    "GitHub": {
      "command": "node",
      "args": ["/absolute/path/ai-mcp/mcp-github/launcher.mjs"],
      "env": { "MCP_SUITE_CONFIG": "/absolute/path/ai-mcp/mcp.config.json" }
    }
  }
}
```

Atlassian 与 Jenkins 的参数结构同理；导出器会按服务注册表生成已安装且启用的服务条目。若路径包含空格，JSON argv 仍作为独立参数传递，无需自行 shell-quote。

## 4. 仓库根与统一配置路径

- 默认从控制脚本实际位置推断仓库根。
- 非标准部署可设置绝对路径 `MCP_SUITE_ROOT`，并可通过 `MCP_SUITE_CONFIG` 指定统一配置文件。
- 相对配置路径由控制脚本解释为仓库根下路径；建议 Host 导出使用绝对路径，减少不同工作目录带来的歧义。
- 禁止把真实配置、Host 导出文件或凭证写入仓库；统一配置样例不代表可连接的真实地址。

## 5. 验证与边界

- `scripts/tests/run-tests.sh --structural` 是无凭证结构模式；模板参考值被服务拒绝时应计为 SKIP，整体退出码为 0。
- `scripts/mcpctl.sh new-service` 仅生成配置检查脚手架；需替换为上游 MCP stdio 适配器后才能运行，不是现成服务实现。
- `scripts/mcpctl.sh preflight --heal` 会先要求明确确认再运行 Bootstrap；默认预检不安装依赖、不创建登录启动任务，也不启动 MCP Server。
- `scripts/tests/run-tests.sh --service <服务ID>` 执行实际 stdio 握手与只读用例，需要本机完整配置与依赖；人工执行前确认用例为只读操作。
- Magpie 桌面集成以生成路由片段为止；未在 Ubuntu 桌面上实际验证的网关行为应标记为待验收。
- 总控不以后台服务方式托管 MCP。Host 负责服务进程生命周期。

## 变更记录

| 版本 | 日期 | 变更人 | 变更摘要 | 原因/关联条目 |
|---|---|---|---|---|
| v1.0.0 | 2026-11-30 | zeek.zhao | 新增 Ubuntu 24 Host stdio 配置、初始化、导出与安全边界 | M11，DEV-022，Issue #101 |
