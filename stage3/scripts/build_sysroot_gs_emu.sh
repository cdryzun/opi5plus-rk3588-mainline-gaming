#!/usr/bin/env bash
# Run on the x86_64 build host: build derived sysroot dir gamestack/sysroot-gs-emu (from the shared mgs-sysroot image).
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
OUT=${OUT:-/var/tmp/opi5p-mainline-gaming/gamestack/sysroot-gs-emu}
OUT_NEW=$OUT.new
cid=""
cleanup() {
  [ -n "$cid" ] && docker rm -f "$cid" >/dev/null 2>&1 || true
  rm -rf "$OUT_NEW"
}
trap cleanup EXIT
docker build --platform linux/arm64 -t mgs-sysroot-gs-emu:trixie-arm64 -f "$HERE/Dockerfile.sysroot-gs-emu" "$HERE"
rm -rf "$OUT_NEW"; mkdir -p "$OUT_NEW"
cid=$(docker create --platform linux/arm64 mgs-sysroot-gs-emu:trixie-arm64 /bin/true)
docker export "$cid" | tar -x -C "$OUT_NEW" --exclude='./dev/*' --exclude='./proc/*' --exclude='./sys/*'
docker rm "$cid" >/dev/null
cid=""
rm -rf "$OUT"; mv "$OUT_NEW" "$OUT"
test -e "$OUT/usr/include/vulkan/vulkan.h" && echo "sysroot ready: $OUT"
