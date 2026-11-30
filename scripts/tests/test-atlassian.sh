#!/usr/bin/env bash
set -euo pipefail
HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
exec node "$HERE/lib/mcp-stdio-test.mjs" --service mcp-atlassian "$@"
