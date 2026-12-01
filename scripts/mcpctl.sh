#!/usr/bin/env bash
# Ubuntu 24 native control-plane entry point. MCP servers remain Host-launched stdio.
set -euo pipefail

MCPCTL_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
MCPCTL_ROOT="$(cd -- "$MCPCTL_DIR/.." && pwd -P)"

# Public non-interactive seams used by CI, Host export, and operators.
usage() {
  cat <<'USAGE'
MCP 服务总控（Ubuntu 24）
用法: scripts/mcpctl.sh [command]
  menu                 打开中文交互菜单（默认）
  status               显示服务配置、依赖与启动命令状态
  diagnose             执行无凭证输出的本地诊断
  config-check         检查统一配置结构和服务就绪状态
  host-export [path]   导出不含凭证的 Host stdio 配置片段
  routes-export [path] 生成本地 Magpie 路由 JSON
  bootstrap [--check|--rebuild] [--service <Id|配置段>] 检查、初始化或重建服务依赖
  preflight [--heal]   执行预检并保存无凭证摘要；--heal 显式确认 Bootstrap
  setup-github         安装并校验官方 Linux GitHub MCP 二进制
  new-service          交互式生成 MCP 服务骨架
  probe [service]       发送 MCP initialize 探活并清理临时进程
  test [test args...]  执行 Node 自检器（无参数等同 --structural）
USAGE
}

log() { printf '%s\n' "$*"; }
fail() { printf '错误：%s\n' "$*" >&2; return 1; }

mcpctl_root() {
  local candidate="${MCP_SUITE_ROOT:-$MCPCTL_ROOT}"
  [[ "$candidate" = /* ]] || { fail "环境变量 MCP_SUITE_ROOT 必须为绝对路径：${candidate}"; return 1; }
  [[ -d "$candidate" && -f "$candidate/mcp.config.sample.json" && -d "$candidate/scripts" ]] || {
    fail "环境变量 MCP_SUITE_ROOT 指向的目录不是本仓库根。请改为正确的仓库根目录，或清除该变量后重试：unset MCP_SUITE_ROOT"; return 1;
  }
  (cd -- "$candidate" && pwd -P)
}

ROOT="$(mcpctl_root)" || exit 2
CONFIG_PATH="${MCP_SUITE_CONFIG:-$ROOT/mcp.config.json}"
[[ "$CONFIG_PATH" = /* ]] || CONFIG_PATH="$ROOT/$CONFIG_PATH"
SAMPLE_PATH="$ROOT/mcp.config.sample.json"

# 服务注册表单一数据源（Linux/Bash）：scripts/lib/services.json（Windows 注册表为 scripts/mcpctl.config.ps1，两端一致性由 CI 校验）。
# 下列数组只是注册表的运行时投影：含路径分隔符的条目按仓库根解析为绝对路径，PATH 命令（如 node）保留原名。
# 任何脚本不得再硬编码服务清单；新增服务只改注册表文件。
REGISTRY_JSON="$ROOT/scripts/lib/services.json"
[[ -f "$REGISTRY_JSON" ]] || { fail "缺少 Linux 服务注册表：scripts/lib/services.json"; exit 2; }
command -v python3 >/dev/null 2>&1 || { fail "缺少运行时 python3；读取服务注册表需要 Python 3。"; exit 2; }

registry_validate() {
  python3 - "$REGISTRY_JSON" <<'PY'
import json, sys
try:
    with open(sys.argv[1], encoding="utf-8") as f: doc=json.load(f)
except (OSError, ValueError):
    print("服务注册表不是合法 JSON：scripts/lib/services.json", file=sys.stderr); sys.exit(3)
services=doc.get("services") if isinstance(doc, dict) else None
if not isinstance(services, list) or not services:
    print("服务注册表缺少非空 services 数组", file=sys.stderr); sys.exit(3)
ids=set(); keys=set(); allowed_stacks={"python","node","binary"}
required=("id","configKey","displayName","gatewayName","stack")
for svc in services:
    if not isinstance(svc, dict) or any(not isinstance(svc.get(f), str) or not svc.get(f) for f in required):
        print(f"服务注册表条目缺少必填字段 {required} 或类型非字符串", file=sys.stderr); sys.exit(3)
    if svc["id"] in ids or svc["configKey"] in keys:
        print(f"服务注册表存在重复 id/configKey：{svc['id']}", file=sys.stderr); sys.exit(3)
    if svc["id"] != "mcp-" + svc["configKey"]:
        print(f"服务注册表 {svc['id']} 的 id 必须为 mcp-<configKey>", file=sys.stderr); sys.exit(3)
    if svc["stack"] not in allowed_stacks:
        print(f"服务注册表 {svc['id']} 的 stack 非法（允许 python/node/binary）", file=sys.stderr); sys.exit(3)
    start=svc.get("startCommand")
    if not isinstance(start, list) or len(start) != 2 or any(not isinstance(v, str) or not v for v in start):
        print(f"服务注册表 {svc['id']} 的 startCommand 应为 [命令, 启动器] 两项", file=sys.stderr); sys.exit(3)
    if not start[1].startswith(svc["id"] + "/"):
        print(f"服务注册表 {svc['id']} 的启动器必须位于 {svc['id']}/ 目录下", file=sys.stderr); sys.exit(3)
    if svc["stack"] == "binary" and (not isinstance(svc.get("binaryPath"), str) or not svc["binaryPath"]):
        print(f"服务注册表 {svc['id']} 的 stack=binary 时必须提供 binaryPath", file=sys.stderr); sys.exit(3)
print("ok")
PY
}
[[ "$(registry_validate)" == "ok" ]] || exit 2

registry_field() {
  python3 - "$REGISTRY_JSON" "$1" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as f: doc=json.load(f)
for svc in doc.get("services", []):
    value=svc.get(sys.argv[2])
    print("" if value is None else value)
PY
}

registry_runtime_field() {
  python3 - "$REGISTRY_JSON" "$1" "$ROOT" <<'PY'
import json, os, sys
with open(sys.argv[1], encoding="utf-8") as f: doc=json.load(f)
index=int(sys.argv[2]); root=sys.argv[3]
for svc in doc.get("services", []):
    command=svc.get("startCommand") or []
    value=command[index] if index < len(command) and isinstance(command[index], str) else ""
    print(os.path.join(root, value) if "/" in value else value)
PY
}

mapfile -t service_ids   < <(registry_field id)
mapfile -t service_names < <(registry_field displayName)
mapfile -t config_keys   < <(registry_field configKey)
mapfile -t stacks        < <(registry_field stack)
mapfile -t commands      < <(registry_runtime_field 0)
mapfile -t command_args  < <(registry_runtime_field 1)
mapfile -t binary_paths  < <(registry_field binaryPath)
(( ${#service_ids[@]} > 0 )) || { fail "服务注册表没有任何服务条目"; exit 2; }
for _field_array in service_names config_keys stacks commands command_args binary_paths; do
  eval "(( \${#${_field_array}[@]} == \${#service_ids[@]} )) || { fail \"服务注册表字段 ${_field_array} 与服务条数不一致\"; exit 2; }"
done
unset _field_array

need_cmd() { command -v "$1" >/dev/null 2>&1 || { fail "缺少运行时 $1；请先安装并重试。"; return 1; }; }

# 必填字段以统一配置 Schema 为契约（definitions.<配置段>.required，排除 enabled），不再按服务硬编码。
schema_required_fields() {
  local key="$1"
  python3 - "$ROOT/mcp.config.schema.json" "$key" <<'PY'
import json, sys
try:
    with open(sys.argv[1], encoding="utf-8") as f: schema=json.load(f)
except (OSError, ValueError):
    sys.exit(3)
fields=schema.get("definitions", {}).get(sys.argv[2], {}).get("required", [])
print(" ".join(f for f in fields if isinstance(f, str) and f != "enabled"))
PY
}

# JSON values are accessed through Python stdlib; stdout contains only the requested value, never the whole config.
json_value() {
  local expression="$1"
  python3 - "$CONFIG_PATH" "$expression" <<'PY'
import json, sys
try:
    with open(sys.argv[1], encoding="utf-8") as f:
        value = json.load(f)
    for key in sys.argv[2].split("."):
        value = value[key]
    if isinstance(value, bool): print("true" if value else "false")
    elif value is None: print("")
    elif isinstance(value, (str, int, float)): print(value)
    else: print(json.dumps(value, ensure_ascii=False))
except (OSError, ValueError, KeyError, TypeError):
    sys.exit(3)
PY
}

config_check() {
  need_cmd python3 || return 2
  [[ -f "$CONFIG_PATH" ]] || { log "未找到统一配置：$CONFIG_PATH（可运行配置向导或复制模板）"; return 2; }
  python3 - "$CONFIG_PATH" "$SAMPLE_PATH" "$ROOT/mcp.config.schema.json" <<'PY'
import json, sys
try:
    with open(sys.argv[1], encoding="utf-8") as f: cfg=json.load(f)
    with open(sys.argv[2], encoding="utf-8") as f: sample=json.load(f)
    with open(sys.argv[3], encoding="utf-8") as f: schema=json.load(f)
except (OSError, ValueError):
    print("统一配置或模板不是合法 JSON，或文件不可读。", file=sys.stderr); sys.exit(1)
if not isinstance(cfg, dict) or cfg.get("configVersion") != 1 or not isinstance(cfg.get("services"), dict):
    print("统一配置顶层结构无效（须包含 configVersion=1 与 services 对象）。", file=sys.stderr); sys.exit(1)
errors=[]
for key, spec in schema.get("definitions", {}).get("services", {}).get("properties", {}).items():
    if key not in sample.get("services", {}): errors.append(f"模板缺少配置段 {key}")
    if key not in cfg["services"]: errors.append(f"统一配置缺少配置段 {key}")
    elif not isinstance(cfg["services"][key], dict): errors.append(f"配置段 {key} 必须是对象")
    else:
        required=schema["definitions"].get(key, {}).get("required", [])
        missing=[f for f in required if f not in cfg["services"][key]]
        if missing: errors.append(f"配置段 {key} 缺少必填字段：{', '.join(missing)}")
if errors:
    for e in errors: print("错误："+e, file=sys.stderr)
    sys.exit(1)
print("统一配置结构检查通过（不输出字段值）。")
PY
}

service_enabled() {
  local key="$1" enabled
  enabled="$(json_value "services.$key.enabled" 2>/dev/null || true)"
  [[ "$enabled" != "false" ]]
}

service_ready() {
  local i="$1" id="${service_ids[$1]}" key="${config_keys[$1]}" cmd="${commands[$1]}"
  local config_path="${MCP_SUITE_CONFIG:-$CONFIG_PATH}"
  if [[ ! -f "$config_path" ]]; then printf '配置缺失'; return 0; fi
  local enabled
  enabled="$(MCP_SUITE_CONFIG="$config_path" json_value "services.$key.enabled" 2>/dev/null || true)"
  [[ "$enabled" != false ]] || { printf '已禁用'; return 0; }
  [[ -x "$cmd" || -n "$(command -v "$cmd" 2>/dev/null || true)" ]] || { printf '运行时缺失'; return 0; }
  [[ -f "${command_args[$i]}" ]] || { printf '启动器缺失'; return 0; }
  if [[ "${stacks[$i]}" == python && ! -x "$ROOT/${service_ids[$i]}/venv/bin/python" ]]; then printf 'Python venv 缺失'; return 0; fi
  if [[ "${stacks[$i]}" == node && ! -d "$ROOT/${service_ids[$i]}/node_modules" ]]; then printf 'Node 依赖缺失'; return 0; fi
  if [[ "${stacks[$i]}" == binary && ! -x "${binary_paths[$i]}" ]]; then printf '官方二进制缺失'; return 0; fi
  local field value required_list
  local -a required_fields=()
  required_list="$(schema_required_fields "$key")" || { printf 'Schema 不可读'; return 0; }
  read -r -a required_fields <<< "$required_list"
  for field in "${required_fields[@]}"; do
    value="$(MCP_SUITE_CONFIG="$config_path" json_value "services.$key.$field" 2>/dev/null || true)"
    [[ -n "$value" && ! "$value" =~ ^[[:space:]]*\<.*\>[[:space:]]*$ && ! "$value" =~ (example\.(com|net)|yourcompany|zhangsan|your-name|your-company) ]] || { printf '配置未就绪'; return 0; }
  done
  printf '已就绪'
}

service_pid_file() {
  local i="$1" candidate
  candidate="$ROOT/${service_ids[$i]}/run/service.pid"
  printf '%s' "$candidate"
}

pid_process_owned() {
  local pid="$1" service_id="$2" expected_root="$ROOT/${service_id}/"
  local executable arg
  local -a argv=()
  [[ -r "/proc/$pid/cmdline" && -r "/proc/$pid/stat" ]] || return 1
  executable="$(readlink -f "/proc/$pid/exe" 2>/dev/null || true)"
  mapfile -d '' -t argv < "/proc/$pid/cmdline" 2>/dev/null || return 1
  ((${#argv[@]})) || return 1
  if [[ "$executable" == "$expected_root"* ]]; then return 0; fi
  for arg in "${argv[@]}"; do
    [[ "$arg" == "$expected_root"* ]] && return 0
  done
  return 1
}

process_tree_pids() {
  local root_pid="$1" parent child
  local -a queue=("$root_pid") result=()
  declare -A seen=()
  while ((${#queue[@]})); do
    parent="${queue[0]}"
    queue=("${queue[@]:1}")
    [[ "$parent" =~ ^[1-9][0-9]*$ && -z "${seen[$parent]:-}" ]] || continue
    seen[$parent]=1
    result+=("$parent")
    while IFS= read -r child; do
      [[ "$child" =~ ^[1-9][0-9]*$ && -z "${seen[$child]:-}" ]] && queue+=("$child")
    done < <(ps -o pid= --ppid "$parent" 2>/dev/null | tr -d ' ' || true)
  done
  printf '%s\n' "${result[@]}"
}

legacy_state() {
  local i="$1" pid_file pid
  pid_file="$(service_pid_file "$i")"
  [[ -f "$pid_file" ]] || { printf '无遗留 PID'; return 0; }
  IFS= read -r pid < "$pid_file" || true
  [[ "$pid" =~ ^[1-9][0-9]*$ ]] || { printf '非法 PID 文件（仅可人工检查）'; return 0; }
  if ! kill -0 "$pid" 2>/dev/null; then printf '进程已退出（可清理）'; return 0; fi
  if pid_process_owned "$pid" "${service_ids[$i]}"; then printf '服务进程仍运行（待人工确认）'; else printf 'PID 已被其他进程占用（绝不终止）'; fi
}

cleanup_legacy() {
  local i pid_file pid choice owned
  local -a pids=()
  for i in "${!service_ids[@]}"; do
    pid_file="$(service_pid_file "$i")"
    [[ -f "$pid_file" ]] || continue
    if [[ -L "$pid_file" || ! -f "$pid_file" || "$(realpath -m -- "$(dirname -- "$pid_file")")" != "$(realpath -m -- "$ROOT/${service_ids[$i]}/run")" ]]; then
      printf '%s: PID 文件路径异常；拒绝访问。\n' "${service_ids[$i]}"
      continue
    fi
    IFS= read -r pid < "$pid_file" || true
    if [[ ! "$pid" =~ ^[1-9][0-9]*$ ]] || (( pid > 4194304 )); then printf '%s: PID 文件格式无效；未修改。\n' "${service_ids[$i]}"; continue; fi
    if ! kill -0 "$pid" 2>/dev/null; then
      printf '%s: PID %s 已退出。\n' "${service_ids[$i]}" "$pid"
      read -r -p '移除陈旧 PID 文件？[y/N] ' choice || return 0
      if [[ "$choice" =~ ^[Yy]$ ]]; then rm -f -- "$pid_file"; fi
      continue
    fi
    if ! pid_process_owned "$pid" "${service_ids[$i]}"; then
      printf '%s: PID 已被非本服务进程占用；绝不终止，也不自动删除 PID 文件。\n' "${service_ids[$i]}"
      continue
    fi
    printf '%s: 发现命令路径位于本服务目录的进程 PID %s。\n' "${service_ids[$i]}" "$pid"
    read -r -p '确认结束该进程及其后代？请输入 YES：' choice || return 0
    [[ "$choice" == YES ]] || continue
    mapfile -t pids < <(process_tree_pids "$pid" | tac)
    local child
    for child in "${pids[@]}"; do
      if kill -0 "$child" 2>/dev/null && ! pid_process_owned "$child" "${service_ids[$i]}"; then
        printf '%s: PID %s 的身份已变化；终止流程中止并保留记录。\n' "${service_ids[$i]}" "$child"
        pids=()
        break
      fi
    done
    ((${#pids[@]})) || continue
    for child in "${pids[@]}"; do kill -TERM "$child" 2>/dev/null || true; done
    sleep 2
    for child in "${pids[@]}"; do
      if kill -0 "$child" 2>/dev/null && pid_process_owned "$child" "${service_ids[$i]}"; then kill -KILL "$child" 2>/dev/null || true; fi
    done
    if kill -0 "$pid" 2>/dev/null; then
      printf '%s: 进程仍存在，保留 PID 文件供人工处理。\n' "${service_ids[$i]}"
    else
      rm -f -- "$pid_file"
      printf '%s: 进程树已结束，PID 文件已清理。\n' "${service_ids[$i]}"
    fi
  done
}

print_status() {
  printf '仓库：%s\n配置：%s\n' "$ROOT" "$CONFIG_PATH"
  local i state legacy log_path
  for i in "${!service_ids[@]}"; do
    state="$(service_ready "$i")"; legacy="$(legacy_state "$i")"
    log_path="$ROOT/${service_ids[$i]}/logs/service.log"
    printf '[%s] %-28s %-16s %-28s 日志：%s\n' "${service_ids[$i]}" "${service_names[$i]}" "$state" "$legacy" "$([[ -f "$log_path" ]] && printf '%s（存在）' "$log_path" || printf '%s（未生成）' "$log_path")"
  done
}

diagnose() {
  local check_rc=0
  config_check || check_rc=$?
  print_status
  printf '\n启动命令仅供 Host 按需 stdio 启动，不由 mcpctl 托管。\n'
  local i; for i in "${!service_ids[@]}"; do printf '%s: %q %q\n' "${service_ids[$i]}" "${commands[$i]}" "${command_args[$i]}"; done
  return "$check_rc"
}

host_export() {
  local target="${1:-$HOME/mcp-host-config.json}"
  need_cmd python3 || return 2
  [[ "$target" = /* ]] || target="$PWD/$target"
  python3 - "$ROOT" "$CONFIG_PATH" "$target" "$REGISTRY_JSON" "${service_ids[@]}" <<'PY'
import json, os, sys
root, config_path, target, registry_path, *ids = sys.argv[1:]
with open(registry_path, encoding="utf-8") as f: registry=json.load(f)
start_by_id={svc.get("id"): svc.get("startCommand") for svc in registry.get("services", []) if isinstance(svc, dict)}
servers={}
if os.path.exists(config_path):
    try:
        with open(config_path, encoding="utf-8") as f: cfg=json.load(f)
    except (OSError, ValueError):
        print("统一配置不是合法 JSON；未导出。", file=sys.stderr); sys.exit(1)
else:
    with open(os.path.join(root, "mcp.config.sample.json"), encoding="utf-8") as f: cfg=json.load(f)
commands={}
for sid in ids:
    start=start_by_id.get(sid) or []
    if len(start) != 2: continue
    command, launcher = start
    commands[sid]=(command if "/" not in command else os.path.join(root,command), [os.path.join(root,launcher)])
for sid in ids:
    key=sid.removeprefix("mcp-")
    section=cfg.get("services",{}).get(key,{})
    if section.get("enabled", True) is False: continue
    command,args=commands[sid]
    runnable=(command == "node" or os.path.isfile(command) and os.access(command,os.X_OK))
    runnable = runnable and all(os.path.isfile(arg) for arg in args)
    if not runnable:
        print(f"跳过 {sid}：运行时或启动器尚未安装。")
        continue
    servers[sid]={"command":command,"args":args,"env":{"MCP_SUITE_CONFIG":os.path.realpath(config_path)},"note":"凭证由服务从本机统一配置读取；此导出不含字段值。"}
doc={"_说明":"Host stdio 配置片段。Server 由 Host 按需启动；本文件不含凭证。","mcpServers":servers}
os.makedirs(os.path.dirname(os.path.abspath(target)), exist_ok=True)
import tempfile
fd,tmp=tempfile.mkstemp(prefix=".mcp-host.",dir=os.path.dirname(os.path.abspath(target)))
os.fchmod(fd,0o600)
with os.fdopen(fd,"w",encoding="utf-8") as f: json.dump(doc,f,ensure_ascii=False,indent=2); f.write("\n")
os.replace(tmp,target)
print(f"已导出 {len(servers)} 个 Host 服务配置：{target}（不含明文凭证）。")
PY
}

routes_export() {
  "$ROOT/scripts/gateway-routes.sh" "${1:-$ROOT/gateway.routes.json}"
}

bootstrap() {
  local mode="" selector=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --check|--rebuild)
        [[ -z "$mode" ]] || { fail "Bootstrap 模式重复指定：$1 与 $mode"; return 3; }
        mode="$1"; shift;;
      --service)
        [[ $# -ge 2 ]] || { fail "--service 需要服务 Id 或配置段名"; return 3; }
        selector="$2"; shift 2;;
      *) fail "未知 Bootstrap 选项：$1"; return 3;;
    esac
  done
  [[ "$mode" == "" || "$mode" == --check || "$mode" == --rebuild ]] || { fail "未知 Bootstrap 选项：$mode"; return 3; }
  need_cmd python3 || return 2; need_cmd node || return 2; need_cmd npm || return 2
  local i id stack index
  local -a targets=()
  if [[ -n "$selector" ]]; then
    for index in "${!service_ids[@]}"; do
      [[ "${service_ids[$index]}" == "$selector" || "${config_keys[$index]}" == "$selector" ]] && targets+=("$index")
    done
    if [[ ${#targets[@]} -eq 0 ]]; then fail "未知服务：$selector"; return 3; fi
  else
    targets=("${!service_ids[@]}")
  fi
  for i in "${targets[@]}"; do
    id="${service_ids[$i]}"; stack="${stacks[$i]}"
    if [[ "$stack" == python ]]; then
      if [[ "$mode" == --check ]]; then [[ -x "$ROOT/$id/venv/bin/python" ]] && log "$id Python venv 已就绪" || log "$id Python venv 缺失"; continue; fi
      if [[ "$mode" == --rebuild ]]; then read -r -p "重建 $id/venv 并删除其现有依赖？请输入 YES：" answer || return 2; [[ "$answer" == YES ]] || { log '已取消重建。'; return 2; }; rm -rf -- "$ROOT/$id/venv"; fi
      python3 -m venv "$ROOT/$id/venv" || return 1
      "$ROOT/$id/venv/bin/python" -m pip install --disable-pip-version-check -r "$ROOT/$id/requirements.txt" || return 1
    elif [[ "$stack" == node ]]; then
      if [[ "$mode" == --check ]]; then [[ -d "$ROOT/$id/node_modules" ]] && log "$id Node 依赖已就绪" || log "$id Node 依赖缺失"; continue; fi
      if [[ "$mode" == --rebuild ]]; then read -r -p "重建 $id/node_modules 并删除其现有依赖？请输入 YES：" answer || return 2; [[ "$answer" == YES ]] || { log '已取消重建。'; return 2; }; rm -rf -- "$ROOT/$id/node_modules"; fi
      npm --prefix "$ROOT/$id" ci || return 1
    fi
  done
  if [[ "$mode" == --check ]]; then return 0; fi
  local key script
  for i in "${targets[@]}"; do
    stack="${stacks[$i]}"
    [[ "$stack" == binary ]] || continue
    key="${config_keys[$i]}"; script="$ROOT/mcp-$key/setup-$key-mcp.sh"
    if [[ ! -f "$script" ]]; then fail "缺少安装脚本：$script"; return 1; fi
    "$script" || return 1
  done
}

probe_services() {
  local selector="${1:-}" id key index config_tmp rc=0 probe_config_path="$CONFIG_PATH"
  if [[ ! -f "$CONFIG_PATH" ]]; then log "未找到统一配置：$CONFIG_PATH"; return 2; fi
  config_tmp="$(mktemp)"
  chmod 600 "$config_tmp"
  if ! python3 - "$CONFIG_PATH" "$config_tmp" "${service_ids[@]}" <<'PY'
import json, sys
source_path, target_path, *ids = sys.argv[1:]
try:
    with open(source_path, encoding="utf-8") as source:
        config = json.load(source)
except (OSError, ValueError):
    print("统一配置不可读取或不是合法 JSON。", file=sys.stderr)
    sys.exit(2)
with open(target_path, "w", encoding="utf-8") as target:
    json.dump(config, target)
PY
  then rm -f -- "$config_tmp"; return 2; fi
  probe_config_path="$config_tmp"
  local -a selected=()
  for index in "${!service_ids[@]}"; do
    id="${service_ids[$index]}"; key="${config_keys[$index]}"
    if [[ -z "$selector" || "$selector" == "$id" || "$selector" == "$key" ]]; then selected+=("$index"); fi
  done
  if [[ -n "$selector" && ${#selected[@]} -eq 0 ]]; then rm -f -- "$config_tmp"; fail "未知服务：$selector"; return 3; fi
  for index in "${selected[@]}"; do
    id="${service_ids[$index]}"; key="${config_keys[$index]}"
    local enabled
    enabled="$(MCP_SUITE_CONFIG="$probe_config_path" json_value "services.$key.enabled" 2>/dev/null || true)"
    if [[ "$enabled" == false ]]; then printf '[跳过] %s：服务已禁用。\n' "$id"; continue; fi
    case "$(MCP_SUITE_CONFIG="$probe_config_path" service_ready "$index")" in
      已就绪) ;;
      *) printf '[受阻] %s：服务依赖或必填配置未就绪。\n' "$id"; rc=2; continue;;
    esac
    local command="${commands[$index]}" argument="${command_args[$index]}"
    local -a argv=()
    if [[ "${stacks[$index]}" == binary ]]; then argv=("${binary_paths[$index]}" "--stdio");
    elif [[ "$command" == node ]]; then argv=(node "$argument");
    else argv=("$command" "$argument"); fi
    printf '[探活] %s：stdio initialize（超时 8 秒）\n' "$id"
    local probe_rc=0
    MCP_SUITE_CONFIG="$probe_config_path" timeout --signal=TERM --kill-after=2s 8s "${argv[@]}" >"$config_tmp.stdout" 2>"$config_tmp.stderr" <<'MCP' || probe_rc=$?
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"mcpctl-probe","version":"1.0.0"}}}
{"jsonrpc":"2.0","method":"notifications/initialized","params":{}}
MCP
    if (( probe_rc == 0 )) && python3 - "$config_tmp.stdout" <<'PY'
import json, sys
try:
    with open(sys.argv[1], encoding="utf-8") as source:
        messages = [json.loads(line) for line in source if line.strip()]
except (OSError, ValueError):
    sys.exit(1)
if not any(message.get("jsonrpc") == "2.0" and message.get("id") == 1 and isinstance(message.get("result"), dict) for message in messages):
    sys.exit(1)
PY
    then
      printf '[通过] %s：initialize 已响应。\n' "$id"
    else
      printf '[失败] %s：未收到有效 initialize 响应（退出码 %s）。\n' "$id" "$probe_rc"
      rc=1
    fi
    if [[ -s "$config_tmp.stderr" ]]; then
      printf '[诊断] %s：服务写入了错误输出；为防止意外包含凭证，已隐藏原始内容。\n' "$id"
    fi
    rm -f -- "$config_tmp.stdout" "$config_tmp.stderr"
  done
  rm -f -- "$config_tmp"
  return "$rc"
}

save_preflight_result() {
  local log_dir="${MCPCTL_LOG_DIR:-$ROOT/logs}" output temporary
  if [[ "$log_dir" != /* ]]; then log_dir="$ROOT/$log_dir"; fi
  output="$log_dir/preflight-last.json"
  mkdir -p -- "$log_dir"
  temporary="$(mktemp "$log_dir/.preflight-last.XXXXXX")"
  chmod 600 "$temporary"
  python3 - "$output" "$temporary" "$ROOT" "$CONFIG_PATH" "$REGISTRY_JSON" <<'PY'
import json, os, sys, tempfile
output, temporary, root, config_path, registry_path = sys.argv[1:]
with open(registry_path, encoding="utf-8") as f: services=json.load(f).get("services", [])
checks=[]
def add(category, item, passed, detail):
    checks.append({"category": category, "item": item, "result": "通过" if passed else "未通过", "detail": detail, "fix": "" if passed else "参见控制台 Bootstrap / 配置提示"})
for tool in ("python3", "node", "npm", "curl", "timeout"):
    import shutil
    add("运行时", tool, shutil.which(tool) is not None, "可定位" if shutil.which(tool) else "未安装或不在 PATH")
try:
    with open(config_path, encoding="utf-8") as source:
        cfg=json.load(source)
    add("统一配置", "mcp.config.json", True, "JSON 可解析；不记录配置值")
except (OSError, ValueError):
    cfg={}
    add("统一配置", "mcp.config.json", False, "缺失或不可解析；未保存配置内容")
for svc in services:
    key, stack = svc.get("configKey", ""), svc.get("stack", "")
    section=cfg.get("services", {}).get(key, {}) if isinstance(cfg, dict) else {}
    if section.get("enabled", True) is False:
        add("服务依赖", key, True, "服务已禁用，跳过")
        continue
    paths={"python": os.path.join(root, svc.get("id",""), "venv","bin","python"), "node": os.path.join(root, svc.get("id",""), "node_modules"), "binary": os.path.join(root, svc.get("binaryPath",""))}
    path=paths.get(stack, "")
    ready=bool(path) and (os.path.isdir(path) if stack == "node" else os.path.isfile(path))
    add("服务依赖", key, ready, "依赖已就绪" if ready else "依赖缺失")
doc={"generatedAt": __import__("datetime").datetime.now().astimezone().isoformat(timespec="seconds"), "checks": checks}
with open(temporary, "w", encoding="utf-8") as target:
    json.dump(doc,target,ensure_ascii=False,indent=2); target.write("\n")
os.replace(temporary,output)
PY
}

show_preflight_result() {
  local log_dir="${MCPCTL_LOG_DIR:-$ROOT/logs}" path
  if [[ "$log_dir" != /* ]]; then log_dir="$ROOT/$log_dir"; fi
  path="$log_dir/preflight-last.json"
  [[ -f "$path" ]] || { log '尚无预检记录；请先运行 preflight。'; return 2; }
  python3 - "$path" <<'PY'
import json, sys
try:
    with open(sys.argv[1], encoding="utf-8") as source:
        doc=json.load(source)
except (OSError, ValueError):
    print("上次预检记录不可读取；请重新运行 preflight。")
    sys.exit(2)
print("上次预检时间：" + str(doc.get("generatedAt", "未知")))
for item in doc.get("checks", []):
    print("[{}] {}：{} — {}".format(item.get("result", "提示"), item.get("category", ""), item.get("item", ""), item.get("detail", "")))
PY
}

preflight() {
  local missing=0 probe_rc=0 tool config_rc=0 choice heal=0
  if [[ "${1:-}" == last ]]; then show_preflight_result; return $?; fi
  if [[ -n "${1:-}" && "${1:-}" != --heal ]]; then fail 'preflight 参数仅支持 --heal 或 last。' || true; return 3; fi
  [[ "${1:-}" == --heal ]] && heal=1
  if [[ "${1:-}" == --heal ]]; then shift; fi
  (($# == 0)) || { fail 'preflight 参数过多。' || true; return 3; }
  for tool in python3 node npm curl timeout; do
    if command -v "$tool" >/dev/null 2>&1; then log "[通过] $tool"; else log "[缺失] $tool"; missing=1; fi
  done
  config_check || { config_rc=$?; missing=1; }
  for i in "${!service_ids[@]}"; do printf '[%s] %s: %s\n' "${service_ids[$i]}" "${service_names[$i]}" "$(service_ready "$i")"; done
  if (( missing == 0 )); then
    probe_services || probe_rc=$?
  fi
  python3 - "$ROOT" "$CONFIG_PATH" "$REGISTRY_JSON" <<'PY'
import json, os, sys
root, config_path, registry_path = sys.argv[1:]
try:
    with open(config_path, encoding="utf-8") as source:
        config=json.load(source)
except (OSError, ValueError):
    config={}
with open(registry_path, encoding="utf-8") as f:
    services=json.load(f).get("services", [])
items=[]
for svc in services:
    key, stack = svc.get("configKey", ""), svc.get("stack", "")
    service=config.get("services",{}).get(key,{})
    if service.get("enabled",True) is False: continue
    if stack=="python": ready=os.path.isfile(os.path.join(root, svc.get("id",""),"venv","bin","python"))
    elif stack=="node": ready=os.path.isdir(os.path.join(root, svc.get("id",""),"node_modules"))
    else: ready=os.path.isfile(os.path.join(root, svc.get("binaryPath","")))
    if not ready: items.append(key)
if items:
    print("依赖环境缺失："+", ".join(items))
    print("修复提示：运行 scripts/mcpctl.sh bootstrap；重建已存在依赖需明确确认 YES。")
PY
  if [[ "${1:-}" == --heal ]]; then
    if (( missing == 0 && probe_rc == 0 )); then log '没有需要 Bootstrap 自愈的缺失项。';
    else
      read -r -p '现在运行 Bootstrap 初始化缺失环境？（仅依赖，不启动 MCP 服务）请输入 YES：' choice || choice=''
      if [[ "$choice" == YES ]]; then bootstrap || return $?; else log '已取消自愈；未修改依赖环境。'; fi
    fi
  elif [[ -t 0 ]] && (( missing != 0 )); then
    read -r -p '检测到缺失依赖；是否运行 Bootstrap 初始化？请输入 YES：' choice || choice=''
    if [[ "$choice" == YES ]]; then bootstrap || return $?; fi
  fi
  save_preflight_result || return 1
  if (( missing != 0 || config_rc != 0 )); then return 2; fi
  return "$probe_rc"
}

config_wizard() {
  [[ -f "$CONFIG_PATH" ]] && { log "配置文件已存在；为避免覆盖凭证，向导不覆盖已有文件：$CONFIG_PATH"; return 2; }
  cp -- "$SAMPLE_PATH" "$CONFIG_PATH"
  chmod 600 "$CONFIG_PATH"
  log "已从模板初始化 $CONFIG_PATH。"
  local editor="${VISUAL:-${EDITOR:-}}"
  if [[ -n "$editor" ]]; then
    read -r -p "用本机编辑器打开配置文件？[y/N] " choice || return 0
    if [[ "$choice" =~ ^[Yy]$ ]]; then
      command -v "${editor%% *}" >/dev/null 2>&1 || { fail "未找到编辑器：${editor%% *}"; return 2; }
      # Split editor command into argv without invoking a shell or interpreting config values.
      read -r -a editor_argv <<< "$editor"
      "${editor_argv[@]}" "$CONFIG_PATH"
    fi
  else
    log "未检测到 VISUAL/EDITOR；可在本机用安全编辑器修改配置。不要把凭证输入到终端、参数或聊天中。"
  fi
  log "配置文件权限已设为 0600；再次运行 config-check 验证结构。"
}

new_service() {
  local id key display stack
  read -r -p '服务目录名（mcp-...）：' id; [[ "$id" =~ ^mcp-[a-z0-9-]+$ ]] || { fail '服务名格式无效。'; return 3; }
  [[ ! -e "$ROOT/$id" ]] || { fail "目录已存在：$id"; return 1; }
  read -r -p '配置段名（小写）：' key; [[ "$key" =~ ^[a-z][a-z0-9]*$ ]] || { fail '配置段名格式无效。'; return 3; }
  read -r -p '显示名：' display; read -r -p '技术栈 [python/node]：' stack
  [[ "$stack" == python || "$stack" == node ]] || { fail '技术栈仅支持 python 或 node。'; return 3; }
  mkdir -p "$ROOT/$id"
  if [[ "$stack" == python ]]; then
    cat > "$ROOT/$id/launcher.py" <<'PY'
#!/usr/bin/env python3
"""MCP service launcher template. Replace adapter setup per upstream server."""
import json
import os
import sys


def main() -> int:
    config_path = os.environ.get("MCP_SUITE_CONFIG") or os.path.join(os.path.dirname(os.path.dirname(__file__)), "mcp.config.json")
    try:
        with open(config_path, encoding="utf-8") as source:
            config = json.load(source)
    except (OSError, json.JSONDecodeError) as error:
        print(f"MCP configuration unavailable: {error.__class__.__name__}", file=sys.stderr)
        return 2
    service_config = config.get("services", {}).get("SERVICE_KEY", {})
    if not isinstance(service_config, dict) or not service_config.get("enabled", True):
        print("MCP service is disabled or not configured", file=sys.stderr)
        return 2
    print("Replace this template with the upstream MCP stdio adapter", file=sys.stderr)
    return 3


if __name__ == "__main__":
    raise SystemExit(main())
PY
    python3 - "$ROOT/$id/launcher.py" "$key" <<'PY'
from pathlib import Path
import sys
path = Path(sys.argv[1])
path.write_text(path.read_text(encoding="utf-8").replace("SERVICE_KEY", sys.argv[2]), encoding="utf-8")
PY
    cat > "$ROOT/$id/requirements.txt" <<'REQ'
# Add pinned upstream dependencies here.
REQ
  else
    cat > "$ROOT/$id/launcher.mjs" <<'JS'
#!/usr/bin/env node
import { readFile } from "node:fs/promises";
import { fileURLToPath } from "node:url";
import path from "node:path";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const configPath = process.env.MCP_SUITE_CONFIG || path.join(root, "mcp.config.json");
let config;
try {
  config = JSON.parse(await readFile(configPath, "utf8"));
} catch (error) {
  console.error(`MCP configuration unavailable: ${error?.name || "Error"}`);
  process.exit(2);
}
const service = config?.services?.SERVICE_KEY;
if (!service || service.enabled === false) {
  console.error("MCP service is disabled or not configured");
  process.exit(2);
}
console.error("Replace this template with the upstream MCP stdio adapter");
process.exit(3);
JS
    python3 - "$ROOT/$id/launcher.mjs" "$key" <<'PY'
from pathlib import Path
import sys
path = Path(sys.argv[1])
path.write_text(path.read_text(encoding="utf-8").replace("SERVICE_KEY", sys.argv[2]), encoding="utf-8")
PY
    chmod +x "$ROOT/$id/launcher.mjs"
    cat > "$ROOT/$id/package.json" <<JSON
{"name":"$id","private":true,"type":"module","scripts":{"start":"node launcher.mjs"}}
JSON
  fi
  log "已生成 $id 骨架（$display / $key），其中启动器是安全配置检查模板（退出码 3 表示待接入上游 MCP）。请按新增服务工作流补充上游适配、Schema、模板、向导、测试、CI 与文档，并再登记注册表。"
}

menu() {
  while true; do
    printf '\n===== MCP 服务总控（Ubuntu 24）=====\n仓库：%s\n配置：%s\n' "$ROOT" "$CONFIG_PATH"
    printf '1) 诊断  2) 清理遗留  3) 状态  4) 配置检查/初始化  5) Bootstrap  6) Host 导出  7) 预检/自愈  8) MCP 探活  9) 路由导出  10) 自检  11) 新服务脚手架  0) 退出\n'
    read -r -p '请选择 [0-11]: ' choice || return 0
    case "$choice" in
      1) diagnose;; 2) cleanup_legacy;; 3) print_status;;
      4) if [[ -f "$CONFIG_PATH" ]]; then config_check; else config_wizard; fi;;
      5) read -r -p '模式 [check/init/rebuild]: ' mode; case "$mode" in check) bootstrap --check;; rebuild) bootstrap --rebuild;; *) bootstrap;; esac;;
      6) read -r -p '输出路径（默认 $HOME/mcp-host-config.json）: ' p; host_export "${p:-$HOME/mcp-host-config.json}";;
      7) read -r -p '预检模式 [normal/heal/last]：' preflight_mode; case "$preflight_mode" in heal) preflight --heal;; last) show_preflight_result;; *) preflight;; esac;;
      8) read -r -p '探活服务（留空=全部启用服务）: ' probe_target; probe_services "$probe_target";;
      9) routes_export;; 10) node "$ROOT/scripts/tests/lib/mcp-stdio-test.mjs" --structural;;
      11) new_service;; 0) return 0;; *) fail '无效选项。';;
    esac
  done
}

cmd="${1:-menu}"; shift || true
case "$cmd" in
  -h|--help|help) usage;;
  menu) menu;;
  status) print_status;;
  diagnose) diagnose;;
  config-check) config_check;;
  config-wizard) config_wizard;;
  host-export) host_export "${1:-}";;
  routes-export) routes_export "${1:-$ROOT/gateway.routes.json}";;
  bootstrap) set +e; bootstrap "$@"; rc=$?; set -e; exit "$rc";;
  preflight) preflight "$@";;
  setup-github) "$ROOT/mcp-github/setup-github-mcp.sh";;
  new-service) new_service;;
  probe) probe_services "${1:-}";;
  test) if (($# == 0)); then set -- --structural; fi; node "$ROOT/scripts/tests/lib/mcp-stdio-test.mjs" "$@";;
  *) usage >&2; fail "未知命令：$cmd"; exit 3;;
esac
