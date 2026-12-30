#!/usr/bin/env bash
# Assemble + publish the stage2 packages. Run via:
#   SYSROOT_DIR=.../sysroot-gs-games builder/run_in_builder.sh <this>
# Produces in $SHARE (default $ROOT/http_share):
#   stage2-games-arm64.tar.zst   bin/ lib/ scripts/ + small data (quake shareware pak0, pspautotests subset)
#   stage2-games-arm64.deps      Debian trixie arm64 runtime package names (one per line)
#   stage2-data.tar.zst          SuperTuxKart 1.5 data (/opt/mgs-stage2/data/stk/data/...)
# and appends their sha256 to $SHARE/SHA256SUMS. Archive members are rooted at opt/mgs-stage2/ (extract with `tar -C /`).
. "$(dirname "$0")/common.sh"
SHARE=${SHARE:-$ROOT/http_share}
SRC=$W/src
REPO_STAGE2=$(cd "$HERE_BUILD/.." && pwd)
P=$STAGE$PREFIX
VERS_FILE=$REPO_STAGE2/VERSIONS.md

mkdir -p "$P"/{bin,lib,scripts,data/quake/id1,data/pspautotests,data/stk,doc}
for b in vkquake supertuxkart PPSSPPHeadless; do
  [ -x "$P/bin/$b" ] || { echo "ERROR: $P/bin/$b missing" >&2; exit 1; }
done

# ---- scripts + docs ---------------------------------------------------------------------------------
install -m0755 "$REPO_STAGE2"/scripts/*.sh "$P/scripts/"
install -m0644 "$REPO_STAGE2"/scripts/parse_stk_profile.py "$P/scripts/"
[ -f "$REPO_STAGE2/README.md" ] && install -m0644 "$REPO_STAGE2/README.md" "$P/doc/README.md"
[ -f "$VERS_FILE" ] && install -m0644 "$VERS_FILE" "$P/doc/VERSIONS.md"

# ---- Quake 1 shareware data (id Software shareware v1.06, redistributable; see LICINFO.TXT) --------
Q=$W/dl/q106
install -m0644 "$Q/ID1/PAK0.PAK" "$P/data/quake/id1/pak0.pak"
install -m0644 "$Q/LICINFO.TXT" "$P/data/quake/LICINFO.TXT"
echo "5906e5998fc3d896ddaf5e6a62e03abb  data/quake/id1/pak0.pak" > "$P/data/quake/pak0.md5"
(cd "$P" && md5sum -c data/quake/pak0.md5)

# ---- pspautotests subset (GPU + a CPU sanity test) + a few small 3D PSPSDK demos --------------------
PT=$SRC/pspautotests
rm -rf "$P/data/pspautotests"; mkdir -p "$P/data/pspautotests/tests" "$P/data/pspautotests/demos"
for d in gpu/simple gpu/primitives gpu/clipping gpu/lighting gpu/texfunc gpu/texcolors gpu/depth gpu/stencil gpu/vertices gpu/transfer gpu/rendertarget gpu/triangle cpu/cpu_alu; do
  [ -d "$PT/tests/$d" ] || { echo "skip missing $d"; continue; }
  mkdir -p "$P/data/pspautotests/tests/$(dirname "$d")"
  cp -a "$PT/tests/$d" "$P/data/pspautotests/tests/$d"
done
# keep only what the runner needs: .prx + expected output/screenshots + resources
find "$P/data/pspautotests" -type f \( -name '*.c' -o -name '*.cpp' -o -name '*.h' -o -name 'Makefile' -o -name '*.o' -o -name '*.elf' -o -name '*.php' \) -delete
cp "$PT/LICENSE.txt" "$P/data/pspautotests/LICENSE.txt"
git -C "$PT" rev-parse HEAD > "$P/doc/pspautotests.rev" 2>/dev/null || echo unknown > "$P/doc/pspautotests.rev"
cp "$PT/README.md" "$P/data/pspautotests/README.md"
for demo in cube.pbp celshading.pbp envmap.pbp blend.pbp; do
  [ -f "$PT/demos/$demo" ] && cp "$PT/demos/$demo" "$P/data/pspautotests/demos/"
done

# ---- SuperTuxKart data (separate tarball) -----------------------------------------------------------
if [ "${SKIP_DATA:-0}" != 1 ]; then
  S=$SRC/SuperTuxKart-1.5-src/data
  rm -rf "$P/data/stk/data"; mkdir -p "$P/data/stk/data"
  tar -C "$S" --exclude='*.xcf' --exclude='*.icns' --exclude='*.plist' --exclude='optimize_data.sh' \
      --exclude='supertuxkart_[0-9]*.png' --exclude='supertuxkart.desktop' -cf - . | tar -C "$P/data/stk/data" -xf -
fi

# ---- runtime package names (Debian trixie arm64) ----------------------------------------------------
DEPS=$STAGE/stage2-games-arm64.deps
{
  "$HERE_BUILD/runtime_deps.sh" "$P" /sysroot
  # dlopen()ed / non-DT_NEEDED runtime needs
  printf '%s\n' libvulkan1 libwayland-client0 libwayland-cursor0 libwayland-egl1 libxkbcommon0 libdecor-0-0 \
                libasound2t64 libshaderc1 python3 time coreutils procps
} | sort -u > "$DEPS"
echo "deps:"; cat "$DEPS"

# ---- tarballs ---------------------------------------------------------------------------------------
mkdir -p "$SHARE"
GAMES=$SHARE/stage2-games-arm64.tar.zst
DATA=$SHARE/stage2-data.tar.zst
tar -C "$STAGE" --owner=0 --group=0 --numeric-owner --exclude='opt/mgs-stage2/data/stk' -cf - opt/mgs-stage2 \
  | zstd -T4 -19 -q -f -o "$GAMES"
if [ "${SKIP_DATA:-0}" != 1 ]; then
  tar -C "$STAGE" --owner=0 --group=0 --numeric-owner -cf - opt/mgs-stage2/data/stk \
    | zstd -T4 -19 --long=27 -q -f -o "$DATA"
fi
cp -f "$DEPS" "$SHARE/stage2-games-arm64.deps"
(
  cd "$SHARE"
  touch SHA256SUMS
  # other helpers append to the same file: serialize with flock and never rewrite their lines
  files=(stage2-games-arm64.tar.zst stage2-games-arm64.deps)
  if [ "${SKIP_DATA:-0}" != 1 ]; then
    files+=(stage2-data.tar.zst)
  fi
  for f in "${files[@]}"; do
    flock SHA256SUMS.lock sh -c 'sed -i "/  $1\$/d" SHA256SUMS; sha256sum "$1" >> SHA256SUMS' _ "$f"
  done
  ls -la "${files[@]}"
  grep -E 'stage2-' SHA256SUMS
)
du -sh "$P" "$P/data/stk"
