#!/usr/bin/env bash
# Install the pinned official GitHub MCP Server Linux release after SHA-256 verification.
set -euo pipefail

VERSION='v2.1.0'
ARCH="$(uname -m)"
case "$ARCH" in
  x86_64|amd64) ASSET='github-mcp-server_Linux_x86_64.tar.gz'; BINARY_NAME='github-mcp-server' ;;
  aarch64|arm64) ASSET='github-mcp-server_Linux_arm64.tar.gz'; BINARY_NAME='github-mcp-server' ;;
  *) printf '[setup] 暂不支持 Linux 架构：%s\n' "$ARCH" >&2; exit 2 ;;
esac
HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
ROOT="$(cd -- "$HERE/.." && pwd -P)"
BIN_DIR="$HERE/bin"
BINARY="$BIN_DIR/github-mcp-server"
FORCE=0
if [[ "${1:-}" == --help || "${1:-}" == -h ]]; then printf '用法：%s [--force]\n' "$0"; exit 0; fi
if [[ "${1:-}" == --force ]]; then FORCE=1; elif (($# > 0)); then printf '用法：%s [--force]\n' "$0" >&2; exit 3; fi

if [[ -x "$BINARY" && $FORCE -eq 0 ]]; then printf '[setup] 二进制已存在：%s（如需重装请加 --force）\n' "$BINARY"; exit 0; fi
command -v curl >/dev/null 2>&1 || { printf '[setup] 缺少 curl。\n' >&2; exit 2; }
command -v sha256sum >/dev/null 2>&1 || { printf '[setup] 缺少 sha256sum。\n' >&2; exit 2; }
command -v tar >/dev/null 2>&1 || { printf '[setup] 缺少 tar。\n' >&2; exit 2; }

base="https://github.com/github/github-mcp-server/releases/download/$VERSION"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/github-mcp-server.XXXXXXXX")"
trap 'rm -rf -- "$tmp"' EXIT HUP INT TERM
archive="$tmp/$ASSET"
checksums="$tmp/checksums.txt"
printf '[setup] 下载官方 Linux %s 发布物 %s\n' "$ARCH" "$VERSION"
curl --fail --location --silent --show-error --retry 2 --connect-timeout 20 --max-time 300 "$base/$ASSET" -o "$archive"
curl --fail --location --silent --show-error --retry 2 --connect-timeout 20 --max-time 120 "$base/github-mcp-server_${VERSION#v}_checksums.txt" -o "$checksums"
expected="$(awk -v asset="$ASSET" '$2==asset || $2=="*" asset {print tolower($1); exit}' "$checksums")"
[[ "$expected" =~ ^[0-9a-f]{64}$ ]] || { printf '[setup] 官方 checksum 文件中未找到资产 SHA-256，停止安装。\n' >&2; exit 1; }
actual="$(sha256sum "$archive" | awk '{print tolower($1)}')"
[[ "$actual" == "$expected" ]] || { printf '[setup] SHA-256 校验失败；未安装文件。\n' >&2; exit 1; }
printf '[setup] SHA-256 校验通过\n'
mkdir -p -- "$BIN_DIR"
# Extract the single expected executable to a temporary path, then atomically replace the target.
member="$(tar -tzf "$archive" | awk '$0=="github-mcp-server" || $0 ~ /\/github-mcp-server$/ {print; exit}')"
[[ -n "$member" ]] || { printf '[setup] 发布归档中未找到 github-mcp-server。\n' >&2; exit 1; }
tar -xOzf "$archive" "$member" > "$tmp/$BINARY_NAME"
chmod 0755 "$tmp/$BINARY_NAME"
"$tmp/$BINARY_NAME" --version >/dev/null 2>&1 || { printf '[setup] 二进制版本检查失败，未安装。\n' >&2; exit 1; }
install -m 0755 "$tmp/$BINARY_NAME" "$BINARY"
printf '[setup] 安装完成：%s\n' "$BINARY"
printf '[setup] 下一步：运行 scripts/mcpctl.sh config-wizard 并在本机填写 services.github（不要提交配置）。\n'
