# Sourced by the build_*.sh scripts. Runs INSIDE mgs-host:trixie (builder/run_in_builder.sh).
set -euo pipefail
ROOT=${ROOT:-/var/tmp/opi5p-mainline-gaming}
W=$ROOT/gamestack/stage2
PREFIX=/opt/mgs-stage2
STAGE=$W/stage          # DESTDIR: $STAGE/opt/mgs-stage2/...
JOBS=${JOBS:-5}
[ "$JOBS" -le 5 ] || JOBS=5
HERE_BUILD=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
WRAP=$ROOT/gamestack/repo/builder/wrappers
export PATH=$WRAP:$PATH
export EXTRA_PKG_CONFIG_PATH=${EXTRA_PKG_CONFIG_PATH:-}
mkdir -p "$W/build" "$STAGE"

# meson cross file generated from the shared template (mesa/cross-aarch64.ini.in)
mk_meson_cross() {
  local tpl=$ROOT/gamestack/repo/mesa/cross-aarch64.ini.in
  [ -f "$tpl" ] || tpl=$HERE_BUILD/../../mesa/cross-aarch64.ini.in
  sed -e "s#@SYSROOT@#/sysroot#g" -e "s#@WRAP@#$WRAP#g" "$tpl" > "$W/build/cross-aarch64.ini"
  echo "$W/build/cross-aarch64.ini"
}
