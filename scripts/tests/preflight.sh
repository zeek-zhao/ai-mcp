#!/usr/bin/env bash
# Linux self-test preflight; checks the local environment without printing configured values.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)"
export MCP_SUITE_ROOT="$ROOT"
export PYTHONUTF8=1
command -v node >/dev/null 2>&1 || { printf '[preflight] 找不到 node。\n' >&2; exit 2; }
printf '[preflight] Node：'; node --version
if command -v python3 >/dev/null 2>&1; then printf '[preflight] Python：'; python3 --version; else printf '[preflight] 缺少 python3。\n' >&2; exit 2; fi
"$ROOT/scripts/mcpctl.sh" config-check
