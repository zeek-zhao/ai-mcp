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
entries=[("mcp-gerrit","Gerrit","python",["mcp-gerrit/venv/bin/python","mcp-gerrit/launcher.py"]),("mcp-github","GitHub","node",["node","mcp-github/launcher.mjs"]),("mcp-jenkins","Jenkins","node",["node","mcp-jenkins/launcher.mjs"]),("mcp-atlassian","Atlassian","python",["mcp-atlassian/venv/bin/python","mcp-atlassian/launcher.py"])]
servers={}
for sid,name,kind,parts in entries:
    command=parts[0] if kind=="node" else os.path.join(root,parts[0])
    args=[os.path.join(root,parts[1])]
    servers[name]={"command":command,"args":args,"env":{"MCP_SUITE_CONFIG":os.path.realpath(config)}}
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
