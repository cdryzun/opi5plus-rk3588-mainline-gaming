#!/usr/bin/env bash
# Assemble out/wine-dxvk-vkd3d-x86_64.tar.zst (top dir mgs-x86/) from the pinned upstream archives.
# Run in mgs-host-x86:trixie (xz, zstd, tar):  docker run --rm -v $PWD:/x86 -w /x86 mgs-host-x86:trixie ./package_wine.sh
# Needs: work/dl/* (fetch_upstreams.sh) and out/tests/*.exe (build_tests.sh).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; cd "$HERE"
WINE_TAG="${WINE_TAG:-11.0}"; DXVK_TAG="${DXVK_TAG:-v3.2.1}"; VKD3D_TAG="${VKD3D_TAG:-v3.2}"
DL=work/dl; OUT="$HERE/out"; STG=work/pkg; PK="$STG/mgs-x86"
rm -rf "$STG"; mkdir -p "$PK"/{dxvk,vkd3d-proton,tests,licenses} "$STG/x"

echo "== wine $WINE_TAG"
tar -C "$STG/x" -xf "$DL/wine-${WINE_TAG}-amd64.tar.xz"
W="$(echo "$STG"/x/wine-*)"; mv "$W" "$PK/wine"; cd "$PK/wine"
# 64-bit only: drop the 32-bit halves, dev tooling, import libs, headers, docs, desktop files
rm -rf lib/wine/i386-unix lib/wine/i386-windows include share/man share/applications
find lib -name '*.a' -delete
rm -f bin/{function_grep.pl,winebuild,winecpp,wineg++,winegcc,winemaker,widl,wmc,wrc,winedump,msidb}
rm -rf share/wine/gecko share/wine/mono
du -sm . | sed 's/^/wine unpacked MiB: /'
cd "$HERE"

echo "== dxvk $DXVK_TAG"
tar -C "$STG/x" -xzf "$DL/dxvk-${DXVK_TAG#v}.tar.gz"
D="$STG/x/dxvk-${DXVK_TAG#v}"
mkdir -p "$PK/dxvk/x64"; cp "$D"/x64/{d3d9,d3d10core,d3d11,dxgi}.dll "$PK/dxvk/x64/"
cp "$D"/LICENSE "$PK/licenses/dxvk.LICENSE.zlib" 2>/dev/null || true

echo "== vkd3d-proton $VKD3D_TAG"
zstd -dc "$DL/vkd3d-proton-${VKD3D_TAG#v}.tar.zst" | tar -C "$STG/x" -x
V="$STG/x/vkd3d-proton-${VKD3D_TAG#v}"
mkdir -p "$PK/vkd3d-proton/x64"; cp "$V"/x64/{d3d12,d3d12core}.dll "$PK/vkd3d-proton/x64/"
cp "$V"/LICENSE "$PK/licenses/vkd3d-proton.LICENSE.LGPL-2.1" 2>/dev/null || true
cp "$PK/wine/share/wine/../../LICENSE" "$PK/licenses/wine.LICENSE.LGPL-2.1" 2>/dev/null || true

echo "== tests + scripts"
cp out/tests/{d3d9_tri,d3d11_tri,d3d12_probe}.exe "$PK/tests/"
cp setup_prefix.sh run_demo.sh mgs_env.sh vkd3d_vk_ext_probe.sh "$PK/"
REQ_JSON="out/vkd3d_required_exts.json"
[ -r "$REQ_JSON" ] || REQ_JSON="$HERE/vkd3d_required_exts.json"
[ -r "$REQ_JSON" ] || { echo "missing vkd3d_required_exts.json (checked out/ and $HERE/)" >&2; exit 1; }
python3 - "$REQ_JSON" "$VKD3D_TAG" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
got = str(data.get("vkd3d_proton_version", ""))
want = sys.argv[2]
if got != want:
    print(f"ERROR: {sys.argv[1]} has vkd3d_proton_version={got!r}, expected {want!r}", file=sys.stderr)
    sys.exit(1)
PY
cp "$REQ_JSON" "$PK/vkd3d_required_exts.json"
cat > "$PK/MANIFEST.txt" <<M
wine        Kron4ek/Wine-Builds ${WINE_TAG} wine-${WINE_TAG}-amd64.tar.xz (64-bit only, i386-* stripped)  LGPL-2.1+
dxvk        doitsujin/dxvk ${DXVK_TAG} x64 d3d9/d3d10core/d3d11/dxgi  zlib
vkd3d-proton HansKristian-Work/vkd3d-proton ${VKD3D_TAG} x64 d3d12/d3d12core  LGPL-2.1+
tests       d3d9_tri.exe d3d11_tri.exe d3d12_probe.exe (mingw-w64 GCC, static libgcc/libstdc++)
M
sha256sum "$DL"/wine-*.tar.xz "$DL"/dxvk-*.tar.gz "$DL"/vkd3d-proton-*.tar.zst >> "$PK/MANIFEST.txt"
chmod +x "$PK"/*.sh

echo "== tar.zst"
tar -C "$STG" --owner=0 --group=0 --numeric-owner -cf - mgs-x86 | zstd -T3 -19 -f -o "$OUT/wine-dxvk-vkd3d-x86_64.tar.zst"
( cd "$OUT" && sha256sum wine-dxvk-vkd3d-x86_64.tar.zst > SHA256SUMS.wine && ls -l wine-dxvk-vkd3d-x86_64.tar.zst )
