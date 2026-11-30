# ai-mcp · 本地 MCP 套件

> 在 Windows 与 Ubuntu 24 本地运行的一组独立 MCP Server，统一对接 Gerrit、GitHub、Jenkins、Atlassian（Jira + Confluence），由各平台原生总控脚本统一配置与诊断，服务由 Host 按需以 stdio 拉起。

| 项目 | 内容 |
|---|---|
| 仓库 | zeek-zhao/ai-mcp |
| 目标平台 | Windows 与 Ubuntu 24（本地运行，优先 stdio 按需拉起） |
| 架构 | 多独立 MCP Server（一服务一进程，禁止单聚合大单体） |
| 协作方式 | GitHub 仓库 + Issue / PR / Milestone 流程 |
| 文档模式 | ISO 风格文档控制（编号、版本、变更记录、台账留痕） |

## 一、快速导航

### 给人看的工程文档（`docs/`）
| 文档 | 路径 | 说明 |
|---|---|---|
| 文档管理规范 | `docs/00-文档管理规范.md` | 编号、版本、状态、目录与变更记录规则，新增文档前必读 |
| 文档台账 | `docs/01-文档台账.md` | 全部文档的登记清单（编号、版本、状态、路径、负责人） |
| 项目计划书 | `docs/planning/项目计划书.md` | 背景、目标、约束、选型、范围 |
| 里程碑规划 | `docs/planning/里程碑规划.md` | M0–M11 里程碑划分与依赖关系 |
| 新增 MCP 服务工作流 | `docs/planning/新增MCP服务工作流.md` | 新增服务的 10 步流程、每步完成判据与 CI 一致性检查覆盖范围 |
| 升级 MCP 服务工作流 | `docs/planning/升级MCP服务工作流.md` | 升级服务的 8 步流程：工具快照对比、差异处理、PR 工具数校验与回滚路径 |
| 架构与决策记录 | `docs/architecture/架构与决策记录.md` | 架构决策（ADR）与取舍理由 |
| 服务接入说明 | `docs/services/服务接入说明.md` | 四个服务的选型、配置段、能力与已知限制 |
| 配置字段说明 | `docs/services/配置字段说明.md` | 统一配置 `mcp.config.json` 的字段表、参考值与填写规则 |
| 自检脚本说明 | `docs/services/自检脚本说明.md` | `scripts/tests/` 自检脚本：Windows / Ubuntu 入口与四态退出码、结构 / 直连 / 网关 / 快照 / 对比模式 |
| 安全与凭证管理 | `docs/security/安全与凭证管理.md` | 凭证、权限、密钥扫描与审计要求 |
| Host 接入配置（Windows） | `docs/host/Host接入配置.md` | Windows Host 接入示例 |
| Ubuntu 24 Host 接入配置 | `docs/host/Ubuntu24-Host接入.md` | Ubuntu stdio 启动、配置导出与安全边界 |
| 任务清单 | `docs/operations/任务清单.md` | 可执行任务条目、状态、依赖、验收标准 |
| 问题记录 | `docs/operations/问题记录.md` | 开发过程中遇到的问题、原因、措施与状态 |
| 更新记录 | `docs/operations/更新记录.md` | 每次版本/提交做了什么的变更日志 |
| 验收记录-M5至M8 | `docs/operations/验收记录-M5至M8.md` | 四服务 Host 握手与连通验收步骤（结论由负责人人工执行后回填） |
| 验收记录-M10 | `docs/operations/验收记录-M10.md` | Host 端到端验收清单：可见 4 个服务、按需拉起、退出无残留、日志无凭证、配置生效时机（结论由负责人人工执行后回填） |

### 给 AI 读的文档（`ai/`）
> AI 进入仓库后，**先读 `ai/README.md`**，按其中的阅读顺序与约束执行。

| 文档 | 路径 | 说明 |
|---|---|---|
| AI 入口说明 | `ai/README.md` | 阅读顺序、工作边界、交付要求 |
| 全局上下文 | `ai/全局上下文.md` | 项目背景、不可更改的架构决策、硬性约束 |
| 实现提示词 | `ai/实现提示词.md` | 按里程碑拆分的可执行提示词 |
| 交付与 PR 规范 | `ai/交付与PR规范.md` | 分支、提交、PR、自检与回执模板 |
| 仓库开发技能 | `skills/ai-mcp-dev/SKILL.md` | 定义性开发技能：架构约束、里程碑流程、交付规范、文档管控与安全红线 |

## 二、受控服务清单

| 代号 | 目录 | 对接系统 | 备注 |
|---|---|---|---|
| A | `mcp-gerrit/` | Gerrit 代码评审 | 评审模型独立，单独封装 |
| B | `mcp-github/` | GitHub / GitHub Enterprise | 本地部署模式，不使用远程托管端点 |
| C | `mcp-jenkins/` | Jenkins CI | **零插件、零实例改造**，仅 REST API 调用 |
| D | `mcp-atlassian/` | Atlassian Jira + Confluence | 一体化本地服务，内网 DC/Server |

## 三、目录结构（目标态）

```
ai-mcp/
├─ README.md
├─ .gitignore
├─ mcp.config.sample.json    # 统一配置模板（四服务共用；字段说明见 docs/services/配置字段说明.md）
├─ mcp.config.schema.json    # 统一配置结构契约（CI 据此校验模板）
├─ mcp.config.json           # 本地真实配置（含凭证，不入库；由配置向导生成）
├─ .github/                 # Issue/PR 模板、CI、CODEOWNERS
├─ docs/                    # 工程文档（人读）
├─ ai/                      # AI 指令文档（AI 读）
├─ scripts/                 # 平台原生总控：Windows PowerShell、Ubuntu Bash
│  └─ lib/
├─ mcp-gerrit/              # 服务目录：启动器（读取统一配置）+ 依赖清单与锁定文件
├─ mcp-github/
├─ mcp-jenkins/
└─ mcp-atlassian/
```

## 四、当前阶段

- 阶段：**M0–M10 的历史范围与验收状态见任务记录；M11 Ubuntu 24 支持在 `ubuntu24` 分支开发，PR #102 尚待评审/合并**。Windows 与 Ubuntu 共用仓库根 `mcp.config.json` 契约；服务仍由 Host 按需通过 stdio 拉起，控制面不托管服务。
- Windows 快速上手：Windows 原生入口是 `scripts/mcpctl.ps1`，菜单 4 配置、5 Bootstrap、7 预检、6 Host 导出；首次运行可用 GitHub 专用 `mcp-github/setup-github-mcp.ps1` 安装经 SHA-256 校验的 `.exe`。依赖检查可单独运行 `scripts/bootstrap.ps1 -Check`（不修改环境），默认 Bootstrap 只创建缺失依赖，`-Rebuild` 会删除既有隔离环境。详见 [`docs/host/Host接入配置.md`](docs/host/Host接入配置.md)。
- Ubuntu 24 快速上手：使用原生 Bash `scripts/mcpctl.sh config-wizard` → `config-check` → `bootstrap` → `preflight` → `host-export <Host 配置路径>`。可选 Python 安装入口 `python3 scripts/install.py check|install|test` 补充依赖检查/安装和结构/只读测试，不替代 Host 导出、预检。详见 [`docs/host/Ubuntu24-Host接入.md`](docs/host/Ubuntu24-Host接入.md)。PowerShell 指南适用于 Windows，不是 Ubuntu 的原生控制面。
- 两端真实 API 测试只运行 `scripts/tests/cases/services.json` 的固定只读调用；结构/MCP initialize 探活不代表上游 API 调用成功，也不代表桌面 Host 集成已验收。目标环境仍需完成实际 Host 验收。
- 两端都要求替换模板参考值；配置与凭证不得提交、输出到日志或放入 Host 配置。统一字段见 `docs/services/配置字段说明.md`。

## 五、安全提示

- 真实 Token、密码、私钥、内部地址**一律不入库**；仓库只保留统一配置模板 `mcp.config.sample.json` 与结构契约 `mcp.config.schema.json`。
- 凭证只写入本地的统一配置 `mcp.config.json`（已被 `.gitignore` 排除），不写入服务目录、日志或 Host 配置文件。
- 若凭证曾在聊天、截图、提交记录中暴露，应立即在对应系统重置，并登记到 `docs/operations/问题记录.md`。
