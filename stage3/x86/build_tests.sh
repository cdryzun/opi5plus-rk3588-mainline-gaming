#!/usr/bin/env bash
# Cross-compile the test programs with mingw-w64 (static libgcc/libstdc++). Run in mgs-host-x86:trixie.
#   docker run --rm -v $PWD:/x86 -w /x86 mgs-host-x86:trixie ./build_tests.sh
# The embedded DXBC headers (tests/tri_*_dxbc.h) are checked in; regenerate them with gen_shaders.sh.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; cd "$HERE/tests"
OUT="${OUT:-$HERE/out/tests}"; mkdir -p "$OUT"
CXX=x86_64-w64-mingw32-g++-posix; command -v $CXX >/dev/null || CXX=x86_64-w64-mingw32-g++
CF="-O2 -s -static -static-libgcc -static-libstdc++ -mconsole -Wall -Wno-unknown-pragmas"
$CXX $CF hlsl2dxbc.cpp  -o "$OUT/hlsl2dxbc.exe"
$CXX $CF d3d9_tri.cpp   -o "$OUT/d3d9_tri.exe"   -ld3d9
if [ -f tri_vs_dxbc.h ]; then
  $CXX $CF d3d11_tri.cpp -o "$OUT/d3d11_tri.exe" -ld3d11 -ldxgi -luuid
else
  echo "tri_*_dxbc.h missing: run gen_shaders.sh first (d3d11_tri.exe skipped)" >&2
fi
$CXX $CF d3d12_probe.cpp -o "$OUT/d3d12_probe.exe" -luuid
( cd "$OUT" && sha256sum *.exe | tee SHA256SUMS.tests && ls -l *.exe )
