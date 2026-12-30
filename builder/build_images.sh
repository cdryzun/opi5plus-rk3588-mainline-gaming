#!/usr/bin/env bash
# Run on the x86_64 build host. Builds the amd64 host builder image and exports the arm64 sysroot.
set -euo pipefail
ROOT=${ROOT:-/var/tmp/opi5p-mainline-gaming}
HERE=$(cd "$(dirname "$0")" && pwd)
docker run --rm --privileged tonistiigi/binfmt --install arm64 >/dev/null
[ -n "${SKIP_HOST:-}" ] || docker build -t mgs-host:trixie -f "$HERE/Dockerfile.host" "$HERE"
docker build --platform linux/arm64 -t mgs-sysroot:trixie-arm64 -f "$HERE/Dockerfile.sysroot" "$HERE"
SR=$ROOT/gamestack/sysroot-arm64
SR_NEW=$SR.new
cid=""
cleanup() {
  [ -n "$cid" ] && docker rm -f "$cid" >/dev/null 2>&1 || true
  rm -rf "$SR_NEW"
}
trap cleanup EXIT
rm -rf "$SR_NEW"
mkdir -p "$SR_NEW"
cid=$(docker create --platform linux/arm64 mgs-sysroot:trixie-arm64 /bin/true)
docker export "$cid" | tar -C "$SR_NEW" -x --exclude='./dev/*' --exclude='./proc/*' --exclude='./sys/*'
docker rm "$cid" >/dev/null
cid=""
rm -rf "$SR"
mv "$SR_NEW" "$SR"
echo "sysroot: $SR ($(du -sh "$SR" | cut -f1))"
