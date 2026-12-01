#!/usr/bin/env bash
# Magpie routes exporter; mirrors the shared registry and sample contract.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
CONFIG="${MCP_SUITE_CONFIG:-$ROOT/mcp.config.json}"
OUT="${1:-$ROOT/gateway.routes.json}"
[[ "$OUT" = /* ]] || OUT="$ROOT/$OUT"
python3 - "$ROOT" "$CONFIG" "$OUT" <<'PY'
import json, os, sys, tempfile
root, config, target = sys.argv[1:]
# 服务清单与启动命令来自 Linux 注册表单一数据源；本脚本不再硬编码服务条目。
with open(os.path.join(root, "scripts", "lib", "services.json"), encoding="utf-8") as f:
    services=json.load(f)["services"]
servers={}
for svc in services:
    command, launcher = svc["startCommand"]
    command=command if "/" not in command else os.path.join(root,command)
    args=[os.path.join(root,launcher)]
    servers[svc["gatewayName"]]={"command":command,"args":args,"env":{"MCP_SUITE_CONFIG":os.path.realpath(config)}}
doc={"mcpServers":servers}
text=json.dumps(doc,ensure_ascii=False,indent=2)+"\n"
for banned in ("token","pat","password","secret","api key"):
    if banned in text.lower():
        print("路由配置生成被拒绝：输出含凭证类字段名称。",file=sys.stderr); sys.exit(1)
os.makedirs(os.path.dirname(os.path.abspath(target)),exist_ok=True)
fd,tmp=tempfile.mkstemp(prefix=".gateway.routes.",dir=os.path.dirname(os.path.abspath(target)))
try:
    with os.fdopen(fd,"w",encoding="utf-8") as f: f.write(text)
    os.chmod(tmp,0o600); os.replace(tmp,target)
except Exception:
    try: os.unlink(tmp)
    except OSError: pass
    raise
print(f"已生成 Magpie 路由配置：{target}（不含凭证；Host 按需启动 stdio 服务）。")
PY
