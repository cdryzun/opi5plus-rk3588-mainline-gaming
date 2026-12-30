#!/usr/bin/env bash
# Runs INSIDE mgs-host:trixie. Strips + packs the staged Mesa into mesa-main-arm64.tar.zst
# (extract on target with: tar --zstd -xf mesa-main-arm64.tar.zst -C /).
set -euo pipefail
ROOT=${ROOT:-/var/tmp/opi5p-mainline-gaming}
TAG=${TAG:?TAG}
PREFIX=${PREFIX:-/opt/mesa-main}
STAGE=$ROOT/mesa/stage-$TAG
HERE=$ROOT/gamestack/repo/mesa
OUT=${OUT:-$ROOT/http_share}
NAME=${NAME:-mesa-main-arm64}
PK=$ROOT/mesa/pkg-$TAG
rm -rf "$PK"; mkdir -p "$PK$PREFIX/bin" "$PK$PREFIX/etc"
cp -a "$STAGE$PREFIX/." "$PK$PREFIX/"
rm -rf "$PK$PREFIX/include" "$PK$PREFIX/lib/pkgconfig" "$PK$PREFIX/share/man" "$PK$PREFIX/share/wayland-protocols" "$PK$PREFIX/share/drirc.d.orig"
find "$PK$PREFIX" -type f \( -name '*.so*' -o -perm -u+x \) -exec sh -c 'file -b "$1" | grep -q "ELF.*aarch64" && aarch64-linux-gnu-strip --strip-unneeded "$1" || true' _ {} \;
install -m 0644 "$HERE/deploy/mesa-env.sh" "$PK$PREFIX/mesa-env.sh"
install -m 0755 "$HERE/deploy/mesa-main-switch" "$PK$PREFIX/bin/mesa-main-switch"
echo "$PREFIX/lib" > "$PK$PREFIX/etc/ld.so.conf.d.mesa-main.conf"

# Verify mandatory Mesa 26.x Panfrost + PanVK + Zink artifacts exist.
for req in \
  "$PK$PREFIX/lib/libvulkan_panfrost.so" \
  "$PK$PREFIX/share/vulkan/icd.d/panfrost_icd.aarch64.json" \
  "$PK$PREFIX/lib/libEGL.so.1" \
  "$PK$PREFIX/lib/libGL.so.1" \
  "$PK$PREFIX/lib/libGLESv2.so.2" \
  "$PK$PREFIX/lib/libgbm.so.1" \
  "$PK$PREFIX/lib/dri/panfrost_dri.so" \
  "$PK$PREFIX/lib/dri/panthor_dri.so" \
  "$PK$PREFIX/lib/dri/zink_dri.so" \
  "$PK$PREFIX/lib/dri/swrast_dri.so" \
  "$PK$PREFIX/mesa-env.sh" \
  "$PK$PREFIX/bin/mesa-main-switch"; do
  [ -e "$req" ] || { echo "MISSING required artifact: $req" >&2; exit 1; }
done

if [ -z "${MESA_SRC:-}" ]; then
  if [ -f "$ROOT/mesa/$TAG/VERSION" ]; then
    MESA_SRC="$ROOT/mesa/$TAG"
  else
    MESA_SRC="$ROOT/mesa/src-$TAG"
  fi
fi
[ -f "$MESA_SRC/VERSION" ] || { echo "ERROR: cannot read Mesa VERSION from $MESA_SRC/VERSION (set MESA_SRC)" >&2; exit 1; }
mesa_version=$(tr -d '[:space:]' < "$MESA_SRC/VERSION")
[ -n "$mesa_version" ] || { echo "ERROR: empty Mesa VERSION in $MESA_SRC/VERSION" >&2; exit 1; }

{
  echo "mesa_tag=$TAG"
  echo "mesa_version=$mesa_version"
  echo "mesa_commit=$(git -C "$MESA_SRC" rev-parse HEAD 2>/dev/null || echo unknown)"
  echo "built=$(date -u +%FT%TZ) target=aarch64 trixie-sysroot cflags=-mcpu=cortex-a76.cortex-a55"
  echo "--- meson options"
  meson introspect --buildoptions "$ROOT/mesa/build-$TAG" 2>/dev/null | python3 -c 'import json,sys
for o in json.load(sys.stdin):
  if o["section"]=="user": print(o["name"],"=",o["value"])' || true
} > "$PK$PREFIX/MANIFEST.txt"
( cd "$PK" && find . -type f -o -type l | sort ) >> "$PK$PREFIX/MANIFEST.txt"

mkdir -p "$OUT"
"$ROOT/gamestack/repo/builder/runtime_deps.sh" "$PK$PREFIX" /sysroot > "$OUT/$NAME.deps"
tar --owner=0 --group=0 --numeric-owner -C "$PK" -cf - opt | zstd -T0 -19 -q -f -o "$OUT/$NAME.tar.zst"
(
  cd "$OUT"
  sha256sum "$NAME.tar.zst" > "$NAME.tar.zst.sha256"
  sha256sum "$NAME.deps" > "$NAME.deps.sha256"
  flock SHA256SUMS.lock sh -c '
    set -eu
    touch SHA256SUMS
    tmp="SHA256SUMS.tmp.$$"
    grep -Ev " ($1\.tar\.zst|$1\.deps)\$" SHA256SUMS > "$tmp" || true
    cat "$1.tar.zst.sha256" "$1.deps.sha256" >> "$tmp"
    mv -f "$tmp" SHA256SUMS
  ' _ "$NAME"
  ls -lh "$NAME.tar.zst" "$NAME.deps"
  cat "$NAME.tar.zst.sha256" "$NAME.deps.sha256"
)
