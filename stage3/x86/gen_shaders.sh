#!/usr/bin/env bash
# Regenerate tests/tri_{vs,ps}_dxbc.h from tests/shaders/*.hlsl using hlsl2dxbc.exe under a native x86-64 Wine.
# Usage (inside a container/host that can run x86-64 Wine; WINE=/path/to/wine/bin/wine):
#   WINE=.../bin/wine ./gen_shaders.sh
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; cd "$HERE/tests"
WINE="${WINE:?set WINE to the wine binary}"; TOOL="${TOOL:-$HERE/out/tests/hlsl2dxbc.exe}"
export WINEPREFIX="${WINEPREFIX:-/tmp/wine-gen}" WINEDEBUG=-all WINEDLLOVERRIDES="mscoree,mshtml=d;winemenubuilder.exe=d"
for s in vs ps; do
  "$WINE" "$TOOL" "Z:$PWD/shaders/tri_$s.hlsl" "Z:$PWD/shaders/tri_$s.dxbc" ${s}_4_0 main
  xxd -i -n "tri_${s}_dxbc" shaders/tri_$s.dxbc | sed 's/^unsigned char/static const unsigned char/; s/^unsigned int/static const unsigned int/' > "tri_${s}_dxbc.h"
done
"$(dirname "$WINE")/wineserver" -k || true
ls -l tri_*_dxbc.h
