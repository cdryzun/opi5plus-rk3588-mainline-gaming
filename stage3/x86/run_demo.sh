#!/usr/bin/env bash
# run_demo.sh [--runner box64|fex|native] [--prefix P] [--driver x11|wayland] [--width W] [--height H] <d3d9|d3d11|d3d12> <seconds> [-- extra exe args]
# Runs the matching test exe under Wine+DXVK/vkd3d-proton and prints its one-line JSON result on stdout.
# d3d12 runs d3d12_probe.exe (device probe + swapchain clear loop). Exit status = test exe exit status.
# Env: MGS_X86_ROOT (default: script dir), MGS_ROOTFS_MNT (default /mnt/x86root), VK_ICD_FILENAMES etc. are passed through.
set -euo pipefail
. "$(dirname "$(readlink -f "$0")")/mgs_env.sh"
PREFIX="${WINEPREFIX_MGS:-$HOME/.mgs-prefix}"; DRIVER=""; W=800; H=480
while [ $# -gt 0 ]; do
  case "$1" in
    --runner) MGS_RUNNER="$2"; shift 2;;
    --prefix) PREFIX="$2"; shift 2;;
    --driver) DRIVER="$2"; shift 2;;
    --width)  W="$2"; shift 2;;
    --height) H="$2"; shift 2;;
    -h|--help) sed -n 2,6p "$0"; exit 0;;
    --) shift; break;;
    -*) mgs_die "unknown option $1";;
    *) break;;
  esac
done
[ $# -ge 2 ] || mgs_die "usage: run_demo.sh [options] <d3d9|d3d11|d3d12> <seconds> [-- args]"
API="$1"; SECS="$2"; shift 2; [ "${1:-}" = -- ] && shift
case "$API" in d3d9) EXE=d3d9_tri.exe;; d3d11) EXE=d3d11_tri.exe;; d3d12) EXE=d3d12_probe.exe;; *) mgs_die "api must be d3d9|d3d11|d3d12";; esac
mgs_select_runner; mgs_export_env "$PREFIX"
prefix_is_ready() {
  local stamp="$PREFIX/.mgs-prefix-ready"
  [ -f "$PREFIX/system.reg" ] || return 1
  [ -f "$stamp" ] || return 1
  [ -f "$PREFIX/user.reg" ] && grep -Fq '[Software\\Wine\\DllOverrides]' "$PREFIX/user.reg" || return 1
  local d
  for d in d3d9 d3d10core d3d11 dxgi; do
    [ -s "$PREFIX/drive_c/windows/system32/$d.dll" ] || return 1
    cmp -s "$MGS_X86_ROOT/dxvk/x64/$d.dll" "$PREFIX/drive_c/windows/system32/$d.dll" || return 1
  done
  for d in d3d12 d3d12core; do
    [ -s "$PREFIX/drive_c/windows/system32/$d.dll" ] || return 1
    cmp -s "$MGS_X86_ROOT/vkd3d-proton/x64/$d.dll" "$PREFIX/drive_c/windows/system32/$d.dll" || return 1
  done
  local expected
  expected=$(
    echo "schema=1"
    (
      cd "$MGS_X86_ROOT" && sha256sum \
        dxvk/x64/d3d9.dll dxvk/x64/d3d10core.dll dxvk/x64/d3d11.dll dxvk/x64/dxgi.dll \
        vkd3d-proton/x64/d3d12.dll vkd3d-proton/x64/d3d12core.dll
    )
  ) || return 1
  [ "$(cat "$stamp")" = "$expected" ]
}
prefix_is_ready || "$MGS_X86_ROOT/setup_prefix.sh" --runner "$MGS_RUNNER" "$PREFIX" >&2
case "$DRIVER" in
  x11) unset WAYLAND_DISPLAY;;
  wayland) unset DISPLAY;;
  "") ;;
  *) mgs_die "driver must be x11|wayland";;
esac
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || echo "warning: neither DISPLAY nor WAYLAND_DISPLAY set; window creation will fail" >&2
OUT="$(mktemp)"; trap 'rm -f "$OUT"' EXIT
set +e
timeout -k 10 "$((SECS + ${MGS_DEMO_GRACE:-240}))" "${MGS_EMU[@]}" "$MGS_WINE/bin/wine" "$MGS_X86_ROOT/tests/$EXE" \
  --seconds "$SECS" --width "$W" --height "$H" "$@" > "$OUT"
RC=$?
set -e
JSON_LINE=$(tr -d '\r' < "$OUT" | grep '^{' | tail -n1 || true)
if [ -n "$JSON_LINE" ]; then
  printf '%s\n' "$JSON_LINE"
else
  [ "$RC" -eq 0 ] && RC=1
  echo "{\"api\":\"$API\",\"exit\":$RC,\"error\":\"no JSON from test (rc=$RC)\"}"
fi
mgs_wineserver -k 2>/dev/null || true
exit $RC
