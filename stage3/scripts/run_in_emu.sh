#!/usr/bin/env bash
# Like builder/run_in_builder.sh but uses mgs-host-emu:trixie (clang/lld for FEX). Run on the x86_64 build host.
ROOT=${ROOT:-/var/tmp/opi5p-mainline-gaming}
SYSROOT_DIR=${SYSROOT_DIR:-$ROOT/gamestack/sysroot-gs-emu}
mkdir -p "$ROOT/gamestack/ccache"
exec docker run --rm -t --name "mgs-emu-$$" \
  -v "$ROOT":"$ROOT" -v "$SYSROOT_DIR":/sysroot:ro \
  -e SYSROOT=/sysroot -e ROOT="$ROOT" -e JOBS -e CCACHE_DIR="$ROOT/gamestack/ccache" -e CCACHE_MAXSIZE=20G \
  -e PATH="/usr/lib/ccache:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
  -w "$ROOT" mgs-host-emu:trixie "$@"
