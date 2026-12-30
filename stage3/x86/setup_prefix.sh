#!/usr/bin/env bash
# setup_prefix.sh [--runner box64|fex|native] [--no-boot] <prefix>
# Creates a minimal 64-bit Wine prefix, installs DXVK (d3d9/d3d10core/d3d11/dxgi) and vkd3d-proton
# (d3d12/d3d12core) into system32 and pins the DLL overrides in the registry. mono/gecko are disabled.
# Run it on the board (inside Box64/FEX) or on any x86-64 Linux host (--runner native).
set -euo pipefail
. "$(dirname "$(readlink -f "$0")")/mgs_env.sh"
BOOT=1
while [ $# -gt 0 ]; do
  case "$1" in
    --runner) MGS_RUNNER="$2"; shift 2;;
    --no-boot) BOOT=0; shift;;
    -h|--help) sed -n 2,7p "$0"; exit 0;;
    --) shift; break;;
    -*) mgs_die "unknown option $1";;
    *) break;;
  esac
done
[ $# -eq 1 ] || mgs_die "usage: setup_prefix.sh [--runner R] <prefix>"
PREFIX="$(mkdir -p "$1" && cd "$1" && pwd)"
READY_STAMP="$PREFIX/.mgs-prefix-ready"
rm -f "$READY_STAMP"
mgs_select_runner; mgs_export_env "$PREFIX"
[ -x "$MGS_WINE/bin/wine" ] || mgs_die "wine not found at $MGS_WINE (set MGS_X86_ROOT)"

if [ "$BOOT" = 1 ] && [ ! -f "$PREFIX/system.reg" ]; then
  echo "[setup] wineboot -u (runner=$MGS_RUNNER) - first start under emulation can take a few minutes"
  mgs_wine wineboot -u || echo "[setup] wineboot returned $? (syswow64/32-bit helper failures are expected: 64-bit-only Wine)"
  mgs_wineserver -w || true
fi
[ -f "$PREFIX/system.reg" ] || mgs_die "prefix was not created (system.reg missing)"
mgs_wineserver -k 2>/dev/null || true; sleep 1

SYS32="$PREFIX/drive_c/windows/system32"; mkdir -p "$SYS32"
for d in d3d9 d3d10core d3d11 dxgi; do install -m644 "$MGS_X86_ROOT/dxvk/x64/$d.dll" "$SYS32/$d.dll"; done
for d in d3d12 d3d12core;           do install -m644 "$MGS_X86_ROOT/vkd3d-proton/x64/$d.dll" "$SYS32/$d.dll"; done

# Registry: DllOverrides = native,builtin for the D3D stack. Edit user.reg offline (wineserver is down),
# preserving any user-defined DllOverrides entries outside the 9 keys managed by this kit.
UREG="$PREFIX/user.reg"; HDR='[Software\\Wine\\DllOverrides]'
NOW_TS=$(date +%s)
HDR="$HDR" NOW_TS="$NOW_TS" awk '
function emit_managed() {
  print "\"d3d9\"=\"native,builtin\""
  print "\"d3d10core\"=\"native,builtin\""
  print "\"d3d11\"=\"native,builtin\""
  print "\"dxgi\"=\"native,builtin\""
  print "\"d3d12\"=\"native,builtin\""
  print "\"d3d12core\"=\"native,builtin\""
  print "\"mscoree\"=\"disabled\""
  print "\"mshtml\"=\"disabled\""
  print "\"winemenubuilder.exe\"=\"disabled\""
}
function is_managed(line) {
  return (line ~ /^"(d3d9|d3d10core|d3d11|dxgi|d3d12|d3d12core|mscoree|mshtml|winemenubuilder\.exe)"=/)
}
index($0, ENVIRON["HDR"]) == 1 {
  found = 1
  in_sec = 1
  print $0
  next
}
in_sec && /^$/ {
  emit_managed()
  print ""
  in_sec = 0
  next
}
in_sec {
  if (!is_managed($0)) print $0
  next
}
{ print }
END {
  if (in_sec) {
    emit_managed()
    print ""
  } else if (!found) {
    print ""
    print ENVIRON["HDR"] " " ENVIRON["NOW_TS"]
    print "#time=1dc0000000000000"
    emit_managed()
    print ""
  }
}
' "$UREG" > "$UREG.new"
mv "$UREG.new" "$UREG"
mkdir -p "$PREFIX/dxvk-cache" "$PREFIX/vkd3d-cache"
{
  echo "schema=1"
  (
    cd "$MGS_X86_ROOT" && sha256sum \
      dxvk/x64/d3d9.dll dxvk/x64/d3d10core.dll dxvk/x64/d3d11.dll dxvk/x64/dxgi.dll \
      vkd3d-proton/x64/d3d12.dll vkd3d-proton/x64/d3d12core.dll
  )
} > "$READY_STAMP.tmp"
mv -f "$READY_STAMP.tmp" "$READY_STAMP"
echo "[setup] prefix ready: $PREFIX"
echo "[setup] next: $MGS_X86_ROOT/run_demo.sh --runner $MGS_RUNNER --prefix $PREFIX d3d11 10"
