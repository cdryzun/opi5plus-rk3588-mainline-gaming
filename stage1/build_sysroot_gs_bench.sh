#!/usr/bin/env bash
# Run on the x86_64 build host. Builds the stage1 derived sysroot (shared sysroot image + extra -dev packages).
set -euo pipefail
ROOT=${ROOT:-/var/tmp/opi5p-mainline-gaming}
HERE=$(cd "$(dirname "$0")" && pwd)
SR=${SYSROOT_DIR:-$ROOT/gamestack/sysroot-gs-bench}
SR_NEW=$SR.new
cid=""
cleanup() {
  [ -n "$cid" ] && docker rm -f "$cid" >/dev/null 2>&1 || true
  rm -rf "$SR_NEW"
}
trap cleanup EXIT
docker build --platform linux/arm64 -t mgs-sysroot:gs-bench -f "$HERE/Dockerfile.sysroot-gs-bench" "$HERE"
rm -rf "$SR_NEW"; mkdir -p "$SR_NEW"
cid=$(docker create --platform linux/arm64 mgs-sysroot:gs-bench /bin/true)
docker export "$cid" | tar -C "$SR_NEW" -x --exclude='./dev/*' --exclude='./proc/*' --exclude='./sys/*'
docker rm "$cid" >/dev/null
cid=""
rm -rf "$SR"; mv "$SR_NEW" "$SR"
echo "sysroot: $SR ($(du -sh "$SR" | cut -f1))"
