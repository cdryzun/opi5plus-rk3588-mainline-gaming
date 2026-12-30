#!/usr/bin/env bash
# Run on the x86_64 build host. Builds the stage2 derived sysroot into gamestack/sysroot-gs-games (idempotent).
set -euo pipefail
ROOT=${ROOT:-/var/tmp/opi5p-mainline-gaming}
W=$ROOT/gamestack/stage2
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=${OUT:-$ROOT/gamestack/sysroot-gs-games}
CTX=$W/sysroot-ctx
rm -rf "$CTX"; mkdir -p "$CTX/vh"
tar -xzf "$W/dl/vulkan-headers.tar.gz" -C "$CTX/vh" --strip-components=1
mkdir -p "$CTX/vulkan-headers-install/include"
cp -a "$CTX/vh/include/." "$CTX/vulkan-headers-install/include/"
cp "$HERE/Dockerfile.sysroot-gs-games" "$CTX/Dockerfile"
docker build --platform linux/arm64 -t mgs-sysroot:gs-games-arm64 "$CTX"
CID=""
cleanup() {
  [ -n "$CID" ] && docker rm -f "$CID" >/dev/null 2>&1 || true
  rm -rf "$OUT.new"
}
trap cleanup EXIT
CID=$(docker create --platform linux/arm64 mgs-sysroot:gs-games-arm64 /bin/true)
rm -rf "$OUT.new"; mkdir -p "$OUT.new"
docker export "$CID" | tar -x -C "$OUT.new" --exclude='dev/*' --exclude='proc/*' --exclude='sys/*'
docker rm "$CID" >/dev/null
CID=""
rm -rf "$OUT"; mv "$OUT.new" "$OUT"
ls "$OUT/usr/include/vulkan/vulkan.h" "$OUT/usr/include/shaderc/shaderc.hpp"
echo "sysroot ready: $OUT"
