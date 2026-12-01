#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)"
CTL="$ROOT/scripts/mcpctl.sh"
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
TMP="$(mktemp -d)"
RUNTIME_LOGS="$(mktemp -d)"
trap 'rm -rf "$TMP" "$RUNTIME_LOGS"' EXIT
export MCPCTL_LOG_DIR="$RUNTIME_LOGS/logs"

bash -n "$CTL" "$ROOT/scripts/gateway-routes.sh" "$ROOT/mcp-github/setup-github-mcp.sh"
"$CTL" --help >/dev/null
"$CTL" config-check >/dev/null 2>&1 && fail 'config-check must report absent local configuration as blocked' || [[ $? -eq 2 ]] || fail 'config-check expected exit 2 without config'
"$CTL" bootstrap --unsupported >/dev/null 2>&1 && fail 'bootstrap must reject unknown options' || [[ $? -eq 3 ]] || fail 'bootstrap invalid option expected exit 3'
"$CTL" bootstrap --check --service gerrit >/dev/null
"$CTL" bootstrap --check --service mcp-github >/dev/null
"$CTL" bootstrap --check --service nosuch >/dev/null 2>&1 && fail 'bootstrap must reject unknown --service selector' || [[ $? -eq 3 ]] || fail 'bootstrap unknown selector expected exit 3'
"$CTL" bootstrap --service >/dev/null 2>&1 && fail 'bootstrap --service requires a value' || [[ $? -eq 3 ]] || fail 'bootstrap --service missing value expected exit 3'
"$CTL" bootstrap --check --rebuild >/dev/null 2>&1 && fail 'bootstrap must reject duplicate mode flags' || [[ $? -eq 3 ]] || fail 'bootstrap duplicate mode expected exit 3'
"$CTL" routes-export "$TMP/routes.json" >/dev/null
python3 - "$TMP/routes.json" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as source:
    routes = json.load(source)
servers = routes.get("mcpServers", {})
assert set(servers) == {"Gerrit", "GitHub", "Jenkins", "Atlassian"}
for route in servers.values():
    assert "MCP_SUITE_CONFIG" in route.get("env", {})
    assert not any(word in json.dumps(route).lower() for word in ("token", "password", "secret"))
PY
"$CTL" host-export "$TMP/host.json" >/dev/null
[[ "$(stat -c '%a' "$TMP/host.json")" == 600 ]] || fail 'Host export permissions must be 0600'
"$CTL" preflight last >/dev/null 2>&1 && fail 'preflight last should fail before any record exists' || [[ $? -eq 2 ]] || fail 'preflight last expected exit 2 without a record'
"$CTL" preflight --unsupported >/dev/null 2>&1 && fail 'preflight must reject unknown options' || [[ $? -eq 3 ]] || fail 'preflight invalid option expected exit 3'
"$CTL" preflight >/dev/null 2>&1 && fail 'preflight must return blocked without config' || [[ $? -eq 2 ]] || fail 'preflight expected exit 2 without config'
[[ "$(stat -c '%a' "$MCPCTL_LOG_DIR/preflight-last.json")" == 600 ]] || fail 'preflight record permissions must be 0600'
! grep -Eiq 'token|password|secret|test' "$MCPCTL_LOG_DIR/preflight-last.json" || fail 'preflight record must not contain config values'
"$CTL" preflight last >/dev/null || fail 'preflight last should display saved record'
"$CTL" test --structural >/dev/null
# A successful MCP initialize probe is tested via an isolated stdio mock and temporary config.
MOCK_ROOT="$TMP/mock-root"
mkdir -p "$MOCK_ROOT/scripts/lib" "$MOCK_ROOT/mcp-gerrit/venv/bin"
cp "$ROOT/mcp.config.sample.json" "$ROOT/mcp.config.schema.json" "$ROOT/gateway.routes.sample.json" "$MOCK_ROOT/"
cp "$CTL" "$MOCK_ROOT/scripts/mcpctl.sh"
cp "$ROOT/scripts/lib/services.json" "$MOCK_ROOT/scripts/lib/services.json"
cat > "$MOCK_ROOT/mock-mcp" <<'PY'
#!/usr/bin/env python3
import json, sys
for line in sys.stdin:
    try:
        message = json.loads(line)
    except ValueError:
        continue
    if message.get("method") == "initialize":
        print(json.dumps({"jsonrpc": "2.0", "id": message["id"], "result": {"protocolVersion": "2024-11-05", "serverInfo": {"name": "mock"}}}), flush=True)
PY
chmod +x "$MOCK_ROOT/mock-mcp"
ln -s "$MOCK_ROOT/mock-mcp" "$MOCK_ROOT/mcp-gerrit/venv/bin/python"
printf '%s\n' '#!/usr/bin/env python3' > "$MOCK_ROOT/mcp-gerrit/launcher.py"
python3 - "$MOCK_ROOT/mcp.config.json" "$ROOT/mcp.config.sample.json" <<'PY'
import json, sys
with open(sys.argv[2], encoding="utf-8") as source:
    config = json.load(source)
for key in config["services"]:
    config["services"][key]["enabled"] = False
config["services"]["gerrit"].update(enabled=True, baseUrl="https://gerrit.invalid", username="test", httpPassword="test")
with open(sys.argv[1], "w", encoding="utf-8") as target:
    json.dump(config, target)
PY
MCP_SUITE_ROOT="$MOCK_ROOT" MCP_SUITE_CONFIG="$MOCK_ROOT/mcp.config.json" "$MOCK_ROOT/scripts/mcpctl.sh" probe gerrit | grep -q '\[通过\].*initialize 已响应' || fail 'probe must complete stdio initialize against a responding mock'
cat > "$MOCK_ROOT/mock-mcp" <<'PY'
#!/usr/bin/env python3
import json, sys
for line in sys.stdin:
    message = json.loads(line)
    if message.get("method") == "initialize":
        print(json.dumps({"jsonrpc": "2.0", "id": 88, "result": {"serverInfo": {"name": "mock"}}}), flush=True)
PY
chmod +x "$MOCK_ROOT/mock-mcp"
if MCP_SUITE_ROOT="$MOCK_ROOT" MCP_SUITE_CONFIG="$MOCK_ROOT/mcp.config.json" "$MOCK_ROOT/scripts/mcpctl.sh" probe gerrit >"$TMP/probe-invalid.out" 2>&1; then
  fail 'probe must reject a response with the wrong JSON-RPC id'
fi
grep -q '未收到有效 initialize 响应' "$TMP/probe-invalid.out" || fail 'probe failure must be reported without leaking raw stderr'
printf 'PASS: mcpctl public command smoke tests\n'
