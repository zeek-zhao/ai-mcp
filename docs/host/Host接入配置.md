# Host 接入配置

| 文档编号 | DOC-HOST-001 |
|---|---|
| 文档名称 | Host 接入配置 |
| 版本 | v1.1.0 |
| 状态 | 生效（A） |
| 密级 | 内部 |
| 作者 | zeek.zhao |
| 创建日期 | 2026-11-25 |
| 最后更新 | 2026-11-30 |
| 关联里程碑 | M3（导出能力）、M5–M8（回填真实命令）、M10、统一配置改造、Magpie 网关接入、环境变量与工作流 |
| 评审人 | 自审 |
| 存放路径 | `docs/host/Host接入配置.md` |

> **阅读范围**：第 1 节是 Windows PowerShell 快速上手；Ubuntu 24 原生 Bash 步骤见 [`Ubuntu24-Host接入.md`](Ubuntu24-Host接入.md)。本文件第 5 节另记录 Magpie 网关模式，其中包含 Ubuntu 22.04 本机 CLI 观测；该观测不等于 Ubuntu 24 Host 验收。服务 API 与各层验证状态见 [`服务接入说明.md`](../services/服务接入说明.md) 和 [`任务清单.md`](../operations/任务清单.md)。
>
> | 范围 | 已有证据 | 未覆盖/未通过 |
> |---|---|---|
> | Windows | PowerShell / `.bat` 流程有仓库实现；Magpie 0.1.4572 的 2026-11-26 登记与调用记录 | 当前执行会话未在 Windows 实机复跑 |
> | Ubuntu 22.04 | Magpie CLI 0.1.5052 已登记四服务并分配 DSH；直接 stdio 的 GitHub/Jenkins/Atlassian 固定只读调用通过 | 无图形会话；未做 Magpie agent/router E2E 和进程回收验收；Gerrit `query_changes` TLS/curl exit 60 |
> | Ubuntu 24 | Bash 控制面与结构性 CI 已合入 | 真实目标机 Host/上游、Magpie agent/router、进程生命周期仍待验收 |
>
> 统一按证据分层：结构校验 → MCP `initialize` → `tools/list` → 真实上游只读 API → 目标 OS/Host 集成 → Magpie agent/router 与进程生命周期；不得用较低层通过替代较高层结论。

> 模型一（ADR-006）：四个服务在 Host 中分别注册为独立 MCP 条目，由 Host 按需 stdio 拉起；mcpctl 菜单 6「导出 Host 配置」可生成本机可用的配置片段（command / args / env 为本机绝对路径，不含明文凭证；统一配置中已禁用的服务不导出）。示例中的路径为示意结构，实际值以本机导出结果为准。配置读取约定见 ADR-007：启动器通过 `env.MCP_SUITE_CONFIG` 找到仓库根统一配置 `mcp.config.json`。

## 0. 路径解析优先级

mcpctl 与四个启动器按同一顺序定位仓库根与统一配置；环境变量缺失时零配置可用：

| 顺序 | 依据 | 结果 |
|---|---|---|
| 1 | 环境变量 `MCP_SUITE_CONFIG`（配置文件的绝对路径） | 直接读取该文件；设置后不再看 `MCP_SUITE_ROOT` |
| 2 | 环境变量 `MCP_SUITE_ROOT`（仓库根目录的绝对路径） | 读取 `<MCP_SUITE_ROOT>\mcp.config.json`；mcpctl 以该目录为仓库根 |
| 3 | 两者都未设置 | 由脚本自身位置推断：`scripts\` 的上一级目录，配置为 `<仓库根>\mcp.config.json` |

- `MCP_SUITE_ROOT` 的生效条件：必须是绝对路径，且目录下存在 `scripts/mcpctl.config.ps1`；任一条不满足即视为无效。
- **无效时不回退**：mcpctl（主菜单、Bootstrap、登录预检）与四个启动器用下面两句原文报错，并给出清除命令——
  - 不是绝对路径：`环境变量 MCP_SUITE_ROOT 必须是仓库根目录的绝对路径，当前为：<值>。请改为正确的仓库根目录，或清除该变量后重试：setx MCP_SUITE_ROOT ""`
  - 不是本仓库根：`环境变量 MCP_SUITE_ROOT 指向的目录不是本仓库根（缺少 scripts/mcpctl.config.ps1）：<值>。请改为正确的仓库根目录，或清除该变量后重试：setx MCP_SUITE_ROOT ""`
- 设置方法：`setx MCP_SUITE_ROOT "<仓库根目录>"`。`setx` 只对之后新开的窗口生效；当前窗口可先执行 `set MCP_SUITE_ROOT=<仓库根目录>`（cmd）或 `$env:MCP_SUITE_ROOT = '<仓库根目录>'`（PowerShell）。
- 生效确认：运行 `scripts/mcpctl.ps1`，横幅会打印一行 `[根路径] 来自环境变量 MCP_SUITE_ROOT` 或 `[根路径] 由脚本位置推断`；Bootstrap 输出同样带这一行；菜单 7 登录预检的「根路径」项写明来源，变量无效时单独报错并给出修复命令。
- 与 Host 直连的关系：Host 条目仍建议保留 `env.MCP_SUITE_CONFIG`（优先级最高，不依赖进程环境）；`MCP_SUITE_ROOT` 主要用于 mcpctl 自身与不想逐条带 env 的场景。
- CI 校验：报错文案在 mcpctl 与四个启动器之间保持一致（防手改漂移），并做「未设置 / 设为仓库根 / 设错」三态自检。

## 1. Windows 快速上手（PowerShell）

> 本节是 Windows 原生路径；Ubuntu 24 请使用 [`Ubuntu24-Host接入.md`](Ubuntu24-Host接入.md) 中的 Bash 步骤。Windows PowerShell / `.bat` 入口与 Linux Bash 入口并非可互换。

前置条件：Windows 10/11、PowerShell 5.1+（或 PowerShell 7）、Git、Node.js/npm，以及常规发行版 Python 3.8+；Gerrit 另需 `curl.exe`。具体 Python 下限以服务文档为准（Gerrit 3.12+，Atlassian 3.10+）。首次联网 Bootstrap 需要下载锁定依赖。Host 需支持 MCP stdio。

在仓库根执行：

```powershell
# 推荐：菜单 4 从模板创建本机配置；只在本机编辑器中填写真实值
.\scripts\mcpctl.ps1
# 按菜单执行：4 配置向导、5 Bootstrap、7 预检、6 Host 导出

# 可选：仅检查已安装依赖，不改动
.\scripts\bootstrap.ps1 -Check

# 可选：直接运行 GitHub 官方 Windows 二进制安装器（v2.1.0，校验 SHA-256）
.\mcp-github\setup-github-mcp.ps1
```

菜单 4 创建配置后，在本机编辑器中填写真实值；不要把凭证放在命令行。菜单 5 初始化仓库内隔离依赖，菜单 7 做预检，菜单 6 导出 Host 条目。Bootstrap 默认只初始化缺失环境；`-Rebuild` 会删除既有隔离环境再重建。菜单 6 写入本机导出文件，目标位置应使用 Host 官方配置位置；仅复制导出条目的 `mcpServers` 配置并按 Host 文档重启应用。凭证只保留在本地 `mcp.config.json`，不要放入 Host 配置、终端参数或 Git。

Windows 验证命令（只做结构检查，无真实配置调用）：

```powershell
.\scripts\tests\run-tests.bat --structural
.\scripts\tests\preflight.bat
```

当前执行环境是 Ubuntu，本轮未在 Windows 上运行 PowerShell / Host；以上命令是按仓库实现核对的说明，不是 Windows 端实测结论。

## 2. 接入原则

- Host 分别为 `mcp-gerrit`、`mcp-github`、`mcp-jenkins`、`mcp-atlassian` 注册独立条目。
- 启动命令由 Host 直接拉起服务进程：command 指向解释器（仓库内 venv 的 `python.exe`，或 PATH 中的 `node`），args 指向各服务的启动器（`mcp-gerrit/launcher.py`、`mcp-github/launcher.mjs`、`mcp-jenkins/launcher.mjs`、`mcp-atlassian/launcher.py`）；**不经过总控脚本托管**。
- 每个条目带 `env.MCP_SUITE_CONFIG`，值为仓库根统一配置文件 `mcp.config.json` 的本机绝对路径；启动器据此读取本服务的配置段（`services.<key>`）。Host 配置中不出现明文 Token。

## 3. 配置示例（结构模板；实际路径以本机导出结果为准）

> 路径示意（`<仓库路径>` 为本机仓库绝对路径；实际值以 `scripts/mcpctl.ps1` 菜单 6 导出结果为准）：

### 3.1 Cursor / 兼容 MCP 的客户端
```json
{
  "mcpServers": {
    "gerrit": {
      "command": "<仓库路径>/mcp-gerrit/venv/Scripts/python.exe（先运行 scripts/bootstrap.ps1 初始化 venv）",
      "args": ["<仓库路径>/mcp-gerrit/launcher.py"],
      "env": { "MCP_SUITE_CONFIG": "<仓库路径>/mcp.config.json" }
    },
    "github": {
      "command": "node（或 node.exe 绝对路径；首次先联网运行 mcp-github/setup-github-mcp.ps1 获取 v2.1.0 二进制）",
      "args": ["<仓库路径>/mcp-github/launcher.mjs"],
      "env": { "MCP_SUITE_CONFIG": "<仓库路径>/mcp.config.json" }
    },
    "jenkins": {
      "command": "node（或 node.exe 绝对路径）",
      "args": ["<仓库路径>/mcp-jenkins/launcher.mjs（先运行 scripts/bootstrap.ps1 安装依赖）"],
      "env": { "MCP_SUITE_CONFIG": "<仓库路径>/mcp.config.json" }
    },
    "atlassian": {
      "command": "<仓库路径>/mcp-atlassian/venv/Scripts/python.exe（先运行 scripts/bootstrap.ps1 初始化）",
      "args": ["<仓库路径>/mcp-atlassian/launcher.py"],
      "env": { "MCP_SUITE_CONFIG": "<仓库路径>/mcp.config.json" }
    }
  }
}
```

> 条目名称可按习惯调整；mcpctl 导出结果使用服务目录名（`mcp-gerrit` 等），并额外附带 `note` 说明字段，Host 一般忽略该字段。

**注入规则（重要）**
- `env` 与 `args` 中一律**不得出现明文 Token/密码**；`env` 只放 `MCP_SUITE_CONFIG`（统一配置文件的本机绝对路径）。凭证只存在于本地被 gitignore 的 `mcp.config.json`，由启动器在进程内读取。
- 推荐用 `scripts/mcpctl.ps1` 菜单 6「导出 Host 配置」生成本机可用的完整片段（含 command / args / env），把其中 `mcpServers` 的内容粘贴到 Host 配置；统一配置中 `enabled=false` 的服务不会导出。
- 修改统一配置 `mcp.config.json` 后无需改 Host 配置：服务下次被 Host 拉起时读取新值（已运行的服务需重启 Host 或重新拉起后才生效）。
- 修改 Host 配置后重启 Host 使其重新按需拉起服务。

### 3.2 Claude Desktop
- 配置文件 `claude_desktop_config.json`，条目结构与 2.1 相同（`mcpServers` 键）；真实示例在 M10 按官方当前文档核对回填。

## 4. 接入验证清单

- [ ] 四个服务条目均被 Host 识别。
- [ ] 每个条目的 `env.MCP_SUITE_CONFIG` 指向本机存在的 `mcp.config.json`。
- [ ] 每个服务可完成一次只读探活调用。
- [ ] Host 配置中不含明文凭证。
- [ ] Host 退出后服务进程随之退出，无残留进程（按 `docs/operations/验收记录-M10.md` 步骤 C 的进程观察命令复核；总控的「遗留进程」检测基于 PID 文件，不覆盖 Host 拉起的进程）。

## 5. Magpie 网关模式（可选）

Magpie 可作为四个服务的**可选中间层**：在本机按命令模式登记启动命令，统一拉起进程，再把工具转给已分配的 agent 或客户端。默认接入方式仍是第 1～3 节的 Host 直连（ADR-006）；网关模式是 ADR-008 定义的例外，按需选用。Windows 与本机 Linux CLI 的实际登记情况、只读验证结果及平台验收边界见 §5.1。

### 5.1 共用配置文件与跨平台路径条件

四个服务的凭证和服务参数集中在一个 JSON 文件 `mcp.config.json` 中，配置结构不因操作系统而改变；由 Windows 或 Linux 启动器按 `services.gerrit`、`services.github`、`services.jenkins`、`services.atlassian` 读取对应段。仓库根中的 `mcp.config.sample.json` 是模板，字段与取值说明见 `docs/services/配置字段说明.md`。真实配置被 `.gitignore` 排除，不能提交到 Git，也不应通过网盘、邮件或其他未经批准的同步方式分发。

**共用同一个文件的条件**：Windows 与 Linux 两端必须各自能访问到同一份受保护的 `mcp.config.json`，而且两边的 `MCP_SUITE_CONFIG` 都指向各自环境中该文件的实际路径。默认启动器按各自仓库根找 `mcp.config.json`；仅当配置位于默认仓库根以外时，才需要在两端分别设置 `MCP_SUITE_CONFIG`。它不是跨操作系统自动同步或远程共享机制；Windows 路径和 Linux 路径通常不同，必须分别设置。若两台机器不能安全访问同一文件，项目当前没有提供同步机制，应分别在本机生成/维护配置；如要自动同步，需要另行设计受控的秘密分发、权限与轮换方案。Linux 配置文件应限制为仅所有者读写（`0600`）；Windows 应使用仅当前用户/授权账户可读的本机 ACL。

```text
Windows Magpie MCP 条目：env.MCP_SUITE_CONFIG = C:\\本机实际路径\\ai-mcp\\mcp.config.json
Linux MCP 客户端条目：env.MCP_SUITE_CONFIG = /本机实际路径/ai-mcp/mcp.config.json
```

以下操作以「两端已安全获得同一配置文件内容，但路径各自独立」为前提。配置格式为仓库根模板 `mcp.config.sample.json` 所示的 JSON（`configVersion: 1` 与四个服务段），两端必须使用相同结构；配置字段定义以 `docs/services/配置字段说明.md` 为准。配置文件中四服务段都必须保留；暂不用的服务将 `enabled` 设为 `false`。任何一端修改配置后，都应重新拉起对应 MCP 进程；Magpie 会复用已启动服务，需等待按需行为所述的空闲回收，或退出并重启 Magpie，之后新配置才会生效。不要把配置文件内容或任何凭证复制进 Magpie 路由、登记命令或 agent 配置。

#### Windows：生成并登记 Magpie 路由

Windows 原生 Magpie 的 CLI 命令形态已在 Magpie 0.1.4572 上实测。先在仓库根运行 `scripts\\mcpctl.bat`（或 `scripts\\mcpctl.ps1`），选择菜单 8 生成本机路由；若真实 `mcp.config.json` 不存在，先选择菜单 4 配置。生成器从服务注册表生成 `gateway.routes.json`，路由只含启动命令、参数和 `env.MCP_SUITE_CONFIG`，文件带本机绝对路径且已忽略，不要提交。按生成器提示在终端逐条执行 `magpie library mcp add ... --local ...` 命令；再按需执行 `magpie library mcp agents <服务名> <agent列表>` 进行分派。登记命令和 agent 分派是两个独立步骤。命令格式与可复制示例见 §5.2；优先直接使用生成器打印的命令，避免手工替换仓库路径。

项目现有 Magpie 运行/验收依据针对 Windows 原生托盘程序；不能将这些命令、托盘行为或实测结果表述成 Linux Magpie 支持。

#### Linux：CLI 已登记；Ubuntu 24 整体验收仍待完成

本机实际验证环境为 Ubuntu 22.04（Linux 6.8 内核），Magpie CLI 0.1.5052；没有图形会话（`DISPLAY`/`WAYLAND_DISPLAY` 未设置），因此这里只能确认 CLI 管理能力，不能据此声称 Magpie 桌面托盘已验证。该 CLI 支持 `magpie library mcp add`、`agents`、`local` 等命令，本机已将 Gerrit、GitHub、Jenkins、Atlassian 四项 stdio 服务登记为仅本机条目，并分配给 DSH agent。登记的命令分别调用本仓库 Python/Node 启动器；每项唯一环境变量是 `MCP_SUITE_CONFIG`，没有把凭证放入 Magpie 条目。配置文件 `/home/dev/data/mcp/mcp.config.json` 已收紧为 `0600`。

Magpie MCP 登记完成后，另用仓库固定用例进行了直接 stdio 握手、工具发现和只读 API 调用（这验证服务端，不等同于经 Magpie agent/router 的端到端验收）：GitHub 46 项工具及 `get_me` 通过；Jenkins 14 项工具及 `getJobs` 通过；Atlassian 98 项工具及 `jira_get_all_projects` 通过；Gerrit 20 项工具握手成功，但 `query_changes` 因 `curl command failed with exit code 60` 失败，TLS 根因未确认，不能关闭证书校验。

仓库入口 `scripts/mcpctl.sh routes-export [输出路径]` 仍只负责导出四项 Linux `mcpServers` JSON，不会自动登记到 Magpie。当前 CLI 实测补充了“可登记”的证据，但本机是 Ubuntu 22.04，尚不能作为 Ubuntu 24 正式平台验收；Magpie 桌面 GUI、经 agent/router 调用、服务进程生命周期/回收也未在本轮验证。Ubuntu 24 完整验收仍需在目标版本验证 Magpie CLI 版本/命令、四项登记、MCP 握手、工具发现、固定只读调用及退出/空闲回收行为。

### 5.2 Windows 路由格式与命令

仓库根的 `gateway.routes.sample.json` 是路由样例（`${MCP_SUITE_ROOT}` 为仓库根占位符，不含凭证与本机信息）；四条 `command` / `args` 与 `scripts/mcpctl.config.ps1` 的 `StartCommand` 一致，由 CI 校验（启动命令变更时样例必须同步）。**推荐用菜单 8 生成本机版本**（见 §5.7）；手工登记时把 `${MCP_SUITE_ROOT}` 换成本机仓库绝对路径：

| 服务名（固定，不加前缀） | command | args | env |
|---|---|---|---|
| `Gerrit` | `${MCP_SUITE_ROOT}\mcp-gerrit\venv\Scripts\python.exe` | `${MCP_SUITE_ROOT}\mcp-gerrit\launcher.py` | `MCP_SUITE_CONFIG=${MCP_SUITE_ROOT}\mcp.config.json` |
| `GitHub` | `node` | `${MCP_SUITE_ROOT}\mcp-github\launcher.mjs` | 同上 |
| `Jenkins` | `node` | `${MCP_SUITE_ROOT}\mcp-jenkins\launcher.mjs` | 同上 |
| `Atlassian` | `${MCP_SUITE_ROOT}\mcp-atlassian\venv\Scripts\python.exe` | `${MCP_SUITE_ROOT}\mcp-atlassian\launcher.py` | 同上 |

登记方式：在 Magpie 界面的 Library → MCP 中逐条录入，或用命令行等价登记（以 Gerrit 为例，其余三条同理；`<仓库根>` 处填真实绝对路径）：

```
magpie library mcp add Gerrit --local "env=MCP_SUITE_CONFIG=<仓库根>\mcp.config.json" -- "<仓库根>\mcp-gerrit\venv\Scripts\python.exe" "<仓库根>\mcp-gerrit\launcher.py"
magpie library mcp agents Gerrit <agent1,agent2,…>
```

填写纪律：
- `args` 里不补 `stdio`（启动器已固定该子命令）；`node` 依赖 PATH。
- 路由里只放 `env.MCP_SUITE_CONFIG`，不得出现任何凭证类字样；凭证仍只在本机 `mcp.config.json`，由启动器在进程内读取。
- 条目含本机绝对路径，登记时标记为仅本机（`--local`），不随同步或备份外传；填好真实路径的版本如需保存，命名为 `gateway.routes.json`（已被 `.gitignore` 排除）。

实测结果（2026-11-26，Magpie 0.1.4572，Windows 原生，本机）：四条登记成功；`env` 透传到启动器（四个启动器均因拿到 `MCP_SUITE_CONFIG` 而正常启动）；工具数 Gerrit 20 / GitHub 46 / Jenkins 14 / Atlassian 98；四条只读调用（`Gerrit__query_changes`、`GitHub__get_me`、`Jenkins__getJobs`、`Atlassian__jira_get_all_projects`）各成功一次。

### 5.3 按需行为（与直连的差异）

- 直连：Host 在首次需要时拉起对应服务，Host 退出后服务退出。
- 网关：Magpie **按服务懒启动**。客户端接入网关、检索工具（`find_tools`）时不会启动任何服务进程；某个服务**第一次被调用**（`call_tool`）时才拉起该服务（实测：依次调用四个服务，服务进程数 0 → 5（Gerrit）→ 7（+GitHub）→ 8（+Jenkins）→ 10（+Atlassian））。会话结束后进程**不立即退出**，Magpie 复用它们供后续会话使用，**空闲约 10 分钟后回收**（实测：会话结束后空闲 568 秒时 10 个进程仍在，599 秒时全部退出）。这是 ADR-006「Host 直连、会话结束即退出」在回收时机上的例外（ADR-008），不是常驻。
- 首次使用（Magpie 尚未缓存工具目录）时，`find_tools` 需要真实发现工具，四个服务会在检索阶段被逐个启动；之后检索走缓存。
- 因此统一配置 `mcp.config.json` 修改后，需要让 Magpie 重新拉起服务（等空闲回收，或退出并重启 Magpie）才会生效。

### 5.4 客户端（网关密钥）分组授权

网关密钥用于给外部客户端发放受限访问，只在 Magpie 内创建与保管，不写入仓库。建议分组如下（**尚未创建**，待负责人按需执行；Atlassian 的范围收窄待确认）：

| 密钥给谁 | 允许的服务 | 工具规模 | 授权方式 |
|---|---|---|---|
| 开发客户端 | Gerrit + GitHub | 66 | 只放行两服务的只读工具 |
| 值班 / CI 机器人 | Jenkins | 14 | 只放行 `getJobs`、`getBuild`、`whoAmI` 等只读工具 |
| 项目文档场景 | Atlassian | 98 → 收窄后更少 | 只放行 `jira_search`、`confluence_search`、`confluence_get_page` 等只读工具；`projectScope` / `spaceScope` 是统一配置的单文件设置，对所有使用者生效，无法只对一把密钥收窄——需要独立范围时须另建使用独立配置的条目（待确认） |
| 手机临时查看 | GitHub + Jenkins | 60 | 只放行只读工具 |

规则：一律只读；写工具（`jira_create_issue`、`confluence_create_page`、`post_review_comment`、GitHub 写接口、`triggerBuild` 等）不给任何客户端。创建密钥时带 `--read-only`，并用 `magpie gateway-key mcp <密钥> <服务>/<工具>…` 逐工具放行。

### 5.5 工具命名

网关给每个工具加服务前缀：`<服务名>__<工具名>`（如 `Gerrit__query_changes`、`Jenkins__getJobs`）。agent 通过网关只看到两个元工具 `find_tools` 与 `call_tool`，按需检索与调用；四个服务共 178 个工具，加前缀后无同名项。

### 5.6 回退到直连

- 撤下网关里的条目：`magpie library mcp off <服务名>`（设置保留，`magpie library mcp on <服务名>` 可恢复）；只从部分 agent 撤下用 `magpie library mcp agents <服务名> <agent,…|none>`。
- 直连配置用 `scripts/mcpctl.ps1` 菜单 6 导出（第 3 节结构）。
- 同一个 agent 不要对同一服务同时启用网关与直连，否则会出现两套同类工具。

### 5.7 用菜单 8 生成本机路由

`scripts/mcpctl.ps1` 菜单 **8. 生成 Magpie 路由配置** 从注册表（`scripts/mcpctl.config.ps1` 的 `StartCommand`）生成本机可用的路由文件，唯一实现是 `scripts/lib/gateway-routes.ps1`：

- 生成位置：仓库根 `gateway.routes.json`（含本机绝对路径，已被 `.gitignore` 排除，不得提交）；UTF-8 无 BOM、2 空格缩进；顶层只有 `mcpServers`，服务名固定为 `Gerrit` / `GitHub` / `Jenkins` / `Atlassian`；`env` 只有 `MCP_SUITE_CONFIG`。
- 根路径取自 `Get-McpRepoRoot`（支持 `MCP_SUITE_ROOT`，见第 0 节）；仓库挪位置后重新生成即可，两份结果只有路径不同。
- 已存在 `gateway.routes.json` 时：先与注册表比对并报告差异（例如手工改坏的 `args`），再选择 `[1] 覆盖` / `[2] 另存为 gateway.routes.<时间戳>.json` / `[3] 取消`；时间戳副本同样被 `.gitignore` 排除。
- 写入前自检：四条路由必须与注册表 `StartCommand` 逐项一致，且不得出现凭证类字样；自检不过则列出原因、不写文件。
- 生成后屏幕打印：文件路径、四条可直接粘贴到终端的登记命令（形式同 §5.2，路径为真实路径）、`magpie library mcp agents` 分派提示、界面录入字段对照。

登记命令已在 Magpie 0.1.4572 上实测：逐条执行后四个服务可经网关调用（2026-11-26）。注意两点：

- Magpie 不允许重名登记——提示 `the library already has a server called …` 时，先 `magpie library mcp rm <服务名>` 再执行登记命令。
- 重新登记后默认不分派 agent，需重新执行 `magpie library mcp agents <服务名> <agent,…>`。

关于 `${MCP_SUITE_ROOT}`：样例里用它作仓库根占位符。**登记阶段** Magpie 原样保存、不展开（2026-11-26 实测：`magpie library mcp show` 显示的 `env.MCP_SUITE_CONFIG` 仍是 `${MCP_SUITE_ROOT}\mcp.config.json`）；**运行时**是否展开＝**待实测**，验证步骤：登记一条带 `${MCP_SUITE_ROOT}` 的探针条目 → 退出并重启 Magpie 托盘使其重新加载 → 经网关调用该探针服务；能完成握手说明已展开，报「统一配置文件不存在」说明未展开。在验证完成之前一律用菜单 8 生成的真实路径。另注意在 PowerShell 里双引号中的 `${MCP_SUITE_ROOT}` 会被 shell 先行展开（变量未设置时变成空串），手工执行含该写法的命令时请用 cmd.exe 或把参数写成单引号。

## 变更记录

| 版本 | 日期 | 变更人 | 变更摘要 | 原因/关联条目 |
|---|---|---|---|---|
| v0.1.0 | 2026-11-25 | zeek.zhao | 建立 Host 接入配置骨架 | 项目初始化 |
| v0.2.0 | 2026-11-25 | zeek.zhao | 升级为模型一可用结构模板：Host 直接拉起、凭证注入规则、遗留进程验证项 | DEV-003/004，ADR-006，Issue #20 |
| v0.3.0 | 2026-11-25 | zeek.zhao | 四条目 command/args 按 StartCommand 回填后的最终形态更新（gerrit venv exe+--config+stdio、node+launcher、venv python+launcher.py） | P0-1/P0-3，DEV-008/009，Issue #39 |
| v0.4.0 | 2026-11-26 | zeek.zhao | 四条目改为启动器形态（gerrit 改为 venv python + launcher.py）并补充 env.MCP_SUITE_CONFIG；接入原则与注入规则改为统一配置口径；验证清单补充 MCP_SUITE_CONFIG 检查项 | 统一配置改造（ADR-007，T-DOC-01，Issue #57） |
| v0.5.0 | 2026-11-26 | zeek.zhao | 验证清单「Host 退出后无残留进程」的复核方法更正：总控的遗留进程检测基于 PID 文件，不覆盖 Host 拉起的进程，改为引用端到端验收清单的进程观察命令 | 与实现对齐（T-VER-03，Issue #71） |
| v0.6.0 | 2026-11-26 | zeek.zhao | 新增第 4 节「Magpie 网关模式（可选）」：四条路由与登记方式、按需行为实测（按服务懒启动、会话结束后空闲约 10 分钟回收）、客户端密钥分组授权建议（尚未创建）、工具命名与回退直连方法 | Magpie 网关接入（TASK-PROXY-01，ADR-008，Issue #85） |
| v0.7.0 | 2026-11-26 | zeek.zhao | 新增第 0 节「路径解析优先级」：`MCP_SUITE_CONFIG` > `MCP_SUITE_ROOT` > 脚本位置推断；`MCP_SUITE_ROOT` 无效时不回退、两句报错原文与清除命令；设置方法、生效确认与 CI 校验说明 | 环境变量与工作流（T-ENV-01，Issue #89） |
| v0.8.0 | 2026-11-26 | zeek.zhao | 新增 6.6「用菜单 8 生成本机路由」：生成位置与格式、已存在时的三种选择、写入前自检、四条登记命令（Magpie 不允许重名登记、重新登记后需重新分派 agent）、`${MCP_SUITE_ROOT}` 登记阶段不展开的实测结论与运行时验证步骤；4.1 样例占位符改为 `${MCP_SUITE_ROOT}`，登记命令改为实测可用的写法 | 环境变量与工作流（T-ENV-02） |
| v0.9.0 | 2026-11-30 | zeek.zhao | 新增 Windows PowerShell 快速上手，明确菜单流程、依赖准备、GitHub 安装器、只读结构测试及未在 Windows 实机执行的限制；链接 Ubuntu 24 原生 Bash 指引 | M11、Issue #101；双平台使用说明
| v1.0.0 | 2026-11-30 | zeek.zhao | 补充共用配置文件的安全条件、本机 Magpie Linux CLI 登记步骤与只读验证结果；区分 Ubuntu 22.04 当前验证和 Ubuntu 24 尚待验收的范围，并记录 Gerrit TLS 失败 | M11；PR #102；本机 Magpie 配置 |
| v1.1.0 | 2026-11-30 | zeek.zhao | 在文档开头增加平台范围、证据层级速览及服务说明/验收任务导航，明确 Windows、Ubuntu 22.04 本机观测与 Ubuntu 24 目标验收不可混同 | T1 文档导航与状态分层 |
