#!/usr/bin/env bash
# Usage: run_in_builder.sh <cmd...>   (run on the x86_64 build host) -> executes inside mgs-host:trixie with sysroot mounted.
ROOT=${ROOT:-/var/tmp/opi5p-mainline-gaming}
SYSROOT_DIR=${SYSROOT_DIR:-$ROOT/gamestack/sysroot-arm64}   # override for a helper-private derived sysroot
mkdir -p "$ROOT/gamestack/ccache"
exec docker run --rm -t --name "mgs-build-$$" \
  -v "$ROOT":"$ROOT" $( [ -d "$SYSROOT_DIR/usr" ] && echo "-v $SYSROOT_DIR:/sysroot:ro" ) \
  -e SYSROOT=/sysroot -e ROOT="$ROOT" -e JOBS -e CCACHE_DIR="$ROOT/gamestack/ccache" -e CCACHE_MAXSIZE=20G \
  -e PATH="/usr/lib/ccache:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
  -w "$ROOT" mgs-host:trixie "$@"
