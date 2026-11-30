#!/usr/bin/env bash
# Cross-platform Node self-test entry point (Ubuntu/Linux).
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)"
TESTS="$ROOT/scripts/tests"
command -v node >/dev/null 2>&1 || { printf '[run-tests] PATH 中找不到 node；退出码 2 = BLOCKED\n' >&2; exit 2; }
args=("$@")
for arg in "${args[@]}"; do case "$arg" in --help|-h|--structural|--snapshot|--diff) skip_preflight=1;; esac; done
if [[ "${skip_preflight:-0}" != 1 ]]; then
  preflight_rc=0
  "$TESTS/preflight.sh" "${args[@]}" || preflight_rc=$?
  [[ $preflight_rc -eq 3 ]] && exit 3
fi
exec node "$TESTS/lib/mcp-stdio-test.mjs" "${args[@]}"
