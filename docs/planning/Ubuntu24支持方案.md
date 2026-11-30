# Ubuntu 24 支持任务书与实施计划

| 文档编号 | DOC-PLAN-005 |
|---|---|
| 文档名称 | Ubuntu24支持方案 |
| 版本 | v1.1.2 |
| 状态 | 评审中（R） |
| 密级 | 内部 |
| 作者 | zeek.zhao |
| 创建日期 | 2026-11-30 |
| 最后更新 | 2026-11-30 |
| 关联里程碑 | M11 |
| 评审人 | 自审（按负责人确认的任务书执行） |
| 存放路径 | `docs/planning/Ubuntu24支持方案.md` |

## 1. 任务书

### 1.1 背景

现有 `main` 分支以 Windows PowerShell 为控制面；服务启动器、自检、GitHub 官方服务二进制和运维文档存在 Windows 特定路径、命令及扩展名。Ubuntu 24 上尚无等价可执行路径。

### 1.2 目标与范围

在 `ubuntu24` 分支支持 Ubuntu 24.04，同时保留现有 Windows PowerShell 工作流与行为。覆盖四个现有 MCP 服务、配置与路径解析、依赖 Bootstrap、诊断/预检/遗留进程清理、Host 配置导出、可选 Magpie 路由生成、自检/快照流程、GitHub MCP 官方二进制安装、文档与 CI。新增服务脚手架仅生成待接入上游适配器的安全模板，不承诺模板本身可作为 MCP Server 运行。

### 1.3 非目标与安全边界

- 不改变各服务 MCP 协议/业务能力、统一配置契约或凭证字段。
- 不托管 MCP Server 后台进程；仍由 Host 按需 stdio 拉起。
- 不以 systemd 常驻任务替代登录预检；Ubuntu 登录触发仅提供可选用户级机制，不默认安装/启用。
- 不提交真实配置、凭证、内部地址、本机绝对路径或运行产物。
- 真实上游账号/桌面 Host 集成的端到端验收由负责人按本文件的验收清单完成。

## 2. 落地计划

| 里程碑 | 任务 | 主要交付 | 验收门槛 |
|---|---|---|---|
| M11.1 任务治理 | 登记 Issue #101、分支、任务清单、问题/更新记录与本方案 | ISO 台账和 Issue 链接 | 台账审计通过，任务和 DEV 编号连续 |
| M11.2 平台接口 | 以 `scripts/mcpctl.sh` 为 Ubuntu 原生入口；保留 PowerShell，复用服务注册、配置契约和测试样例 | Bash 控制面：状态、诊断、Bootstrap、向导、Host 导出、路由、预检、脚手架 | Ubuntu 24 上语法、配置、Mock/结构测试通过；凭证不输出 |
| M11.3 服务与工具链 | Python venv、Node 依赖、GitHub Linux x86_64/arm64 校验安装、跨平台测试入口与快照 | Linux 启动命令、setup 脚本、`run-tests.sh` 等 | 四服务启动命令静态校验；SHA-256 验证；退出码兼容 0/1/2/3 |
| M11.4 CI 与文档 | Ubuntu 24 CI job；更新 README、架构/计划、服务/Host/自检/工作流和 AI 规范 | 平台矩阵与操作文档 | Ubuntu/Windows CI 保留；文档台账一致；无 Windows-only 误导 |
| M11.5 验证与交付 | 全量本机测试、秘密扫描、审查差异、提交、推送、PR | `ubuntu24` → `main` PR | CI 通过；PR 关联 #101；本机提交身份正确；人工验收差距明确 |

## 3. 技术决策与实施原则

1. 保持服务层原样：Python/Node 服务启动器继续由 Host 直接执行，Ubuntu 侧只补齐可执行权限、解释器路径和环境变量。
2. 平台控制面分开：Windows 继续使用 `scripts/mcpctl.ps1`，Ubuntu 新增 `scripts/mcpctl.sh`，避免将 PowerShell 平台差异混入既有 Windows 实现。
3. 唯一配置仍为仓库根 `mcp.config.json`；Linux Host 导出使用 POSIX 绝对路径与 argv 数组，不生成凭证。
4. Bootstrap 安装到服务目录内的 `venv/`、`node_modules/`；下载外部二进制须校验发布方 SHA-256，安装后显式设置执行位。
5. 操作使用当前用户权限，不自动调用 sudo、不安装/启用 systemd 服务，不修改桌面 Host 配置。
6. 登录预检只提供显式、可选的用户级入口；默认不创建 cron/systemd/autostart 项，不托管 MCP Server 常驻进程。
7. 任何清理前限定目标为仓库内已知运行产物/PID 指向的进程；不得通过拼接用户输入执行 shell 命令。

## 4. 风险与缓解

| 风险 | 影响 | 缓解 |
|---|---|---|
| PowerShell 与 Bash 能力漂移 | Ubuntu 体验缺项或测试不对等 | 以平台功能清单逐项对照，CI 两个平台运行结构测试；明确脚本 API 的平台范围 |
| 路径/参数引用差异 | Host 命令无法启动或路径被拆分 | 以 argv 数组导出，加入带空格路径测试与 POSIX 路径测试 |
| Ubuntu 无 Magpie 桌面集成 | 网关在 Ubuntu 不可直接实测 | 路由生成保持 CLI/格式层支持；桌面网关整合列为人工验收/兼容性限制 |
| 下载供应链风险 | 安装恶意或损坏二进制 | 固定版本与资产名，要求下载官方 checksum 并匹配后才解压；临时目录自动清理 |
| 真实凭证测试缺失 | 只能证明 Mock/结构行为 | CI 不使用凭证；真实外部系统测试由负责人执行并记录，不将凭证放入仓库 |
| 本机缺少外部系统/桌面 Host | 无法做真实端到端验收 | 区分自动化验证与待人工验收，不将未执行项描述为已通过 |

## 5. 验收标准

- 四服务在 Ubuntu 24 可由 Host 以独立 stdio 服务运行；Linux 启动命令、依赖环境和 GitHub 官方二进制可诊断。
- CLI 支持配置检查/交互维护、依赖检查/创建/重建、状态/诊断、MCP initialize 探活、遗留 PID 清理、Host 配置导出、网关路由生成、预检与环境自愈、服务脚手架。
- 配置与凭证安全规则、原有 Windows 支持和 Windows 测试入口不回退。
- Bash/Linux/Node/Python 与 PowerShell 文档、CI、测试齐全；无凭证与本机数据提交。
- 所有项目文档符合台账、版本、变更记录和记录追加要求；PR 关联 Issue #101。
- 真正的 Ubuntu Host 和上游服务只读调用若未被本机执行，标注为待负责人验收。

## 6. 负责人确认与状态

任务范围、从 main 创建普通 `ubuntu24` 分支、保留 Windows 并增加 Linux 原生等价平台机制已由负责人确认（2026-11-30）。计划风险清单按本文件执行；计划确认阶段完成后进入实现。

### 6.1 实施进展（2026-11-30）

- Ubuntu 原生 Bash 控制器、Host/路由导出、测试入口与 Linux GitHub MCP 安装器已进入实现；Windows PowerShell 和 `.bat` 入口保留。新增服务脚手架目前只生成配置检查模板，必须替换为上游 MCP stdio 适配器后才能运行；不纳入“现有四服务可用”的完成断言。
- 公共 `probe [service]` 入口发送 `initialize` 与 `notifications/initialized`，校验 JSON-RPC `id` 和 `result`；本地隔离 stdio mock 已覆盖成功与错误 ID 响应。探活非零退出路径不会被 Bash `errexit` 截断，失败时仅提示存在错误输出，不显示任何 stderr 原文以防泄露。该验证仅证明控制器协议路径，不等价于真实服务/Host/凭证验收。
- Ubuntu CI 工作流的嵌入式一致性与网关检查已在当前环境执行通过，yq 解析工作流通过；配置 Schema Python 检查需安装 CI 中已有的 `jsonschema` 依赖后验证。预检会生成权限 0600 的 `logs/preflight-last.json`（仅检查类别/状态，不记录统一配置内容），支持查看最近记录；明确传入 `--heal` 才会询问是否运行 Bootstrap，默认仅报告修复命令，不启动 MCP 服务。菜单分离预检、自愈和探活。
- 当前工作仍需完成控制器差异审查、完整 CI/安全回归、清理本机临时测试依赖、更新执行记录并创建 PR。真实 Ubuntu 桌面 Host 和四个上游系统均待负责人验收。

## 变更记录

| 版本 | 日期 | 变更人 | 变更摘要 | 原因/关联条目 |
|---|---|---|---|---|
| v1.0.0 | 2026-11-30 | zeek.zhao | 新增 Ubuntu 24 支持任务书、M11 落地计划、风险与验收标准 | Issue #101；负责人确认 |
| v1.1.0 | 2026-11-30 | zeek.zhao | 记录 Bash 探活公共接口、mock initialize 回归与 CI 验证进展；补充待完成验收限制 | TASK-UBU24-01；DEV-022；Issue #101 |
| v1.1.1 | 2026-11-30 | zeek.zhao | 明确不创建自动启动/后台托管，补充控制器安全审查与待验收边界 | TASK-UBU24-03；Issue #101 |
| v1.1.2 | 2026-11-30 | zeek.zhao | 说明新增服务脚手架的适配器限制及公共烟测隔离日志路径 | TASK-UBU24-01；Issue #101 |
