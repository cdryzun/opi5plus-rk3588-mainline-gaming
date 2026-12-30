#!/usr/bin/env bash
# Runs INSIDE the mgs-host:trixie container (use builder/run_in_builder.sh).
# Builds Mesa for aarch64: Panfrost (GL/GLES) + PanVK + Zink + llvmpipe + EGL/GLX/GBM, wayland+x11.
# Env: MESA_SRC (source dir), OUT (staging DESTDIR parent), PREFIX (default /opt/mesa-main), JOBS
set -euo pipefail
ROOT=${ROOT:-/var/tmp/opi5p-mainline-gaming}
MESA_SRC=${MESA_SRC:?MESA_SRC required}
TAG=${TAG:-$(basename "$MESA_SRC")}
PREFIX=${PREFIX:-/opt/mesa-main}
JOBS=${JOBS:-$(nproc)}
WRAP=$ROOT/gamestack/repo/builder/wrappers
HOST_TOOLS=$ROOT/gamestack/host-tools/$TAG
BUILD=$ROOT/mesa/build-$TAG
STAGE=$ROOT/mesa/stage-$TAG
HERE=$ROOT/gamestack/repo/mesa
export PATH=$WRAP:$PATH
mkdir -p "$ROOT/gamestack/ccache"

# ---- pass 1: native mesa_clc + precomp compiler (host tools) ----
if [ ! -x "$HOST_TOOLS/bin/mesa_clc" ] || [ ! -x "$HOST_TOOLS/bin/panfrost_compile" -a ! -x "$HOST_TOOLS/bin/precomp_compiler" -a -z "$(ls "$HOST_TOOLS/bin" 2>/dev/null | grep -i precomp)" ]; then
  # host tools MUST use shared LLVM: static LLVM + libclang-cpp.so double-registers and mesa_clc segfaults
  [ -d "$BUILD-host" ] && [ -z "${CLEAN_HOST:-}" ] || { rm -rf "$BUILD-host"; (unset SYSROOT; meson setup "$BUILD-host" "$MESA_SRC" --prefix="$HOST_TOOLS" --buildtype=release \
    -Dgallium-drivers=panfrost -Dvulkan-drivers=panfrost -Dplatforms= -Dglx=disabled -Degl=disabled -Dgbm=disabled \
    -Dgles1=disabled -Dgles2=disabled -Dopengl=true -Dllvm=enabled -Dshared-llvm=enabled -Dvideo-codecs= \
    -Dmesa-clc=enabled -Dinstall-mesa-clc=true -Dprecomp-compiler=enabled -Dinstall-precomp-compiler=true \
    -Dbuild-tests=false -Dtools= -Dvalgrind=disabled -Dlibunwind=disabled -Dlmsensors=disabled); }
  (unset SYSROOT; meson configure "$BUILD-host" -Dshared-llvm=enabled >/dev/null; ninja -C "$BUILD-host" -j"$JOBS" install)
fi
ls -la "$HOST_TOOLS/bin"
[ "${MODE:-}" = host ] && exit 0
"$ROOT/gamestack/repo/builder/build_host_wayland_scanner.sh"
WLP=$ROOT/gamestack/host-tools/wayland
ln -sf "$WLP/bin/wayland-scanner" /usr/bin/wayland-scanner   # ephemeral builder container only
export PATH=$WLP/bin:$HOST_TOOLS/bin:$PATH
export PKG_CONFIG_PATH=$WLP/lib/x86_64-linux-gnu/pkgconfig:$WLP/lib/pkgconfig:$WLP/share/pkgconfig

# ---- pass 2: aarch64 cross build ----
sed -e "s#@SYSROOT@#/sysroot#g" -e "s#@WRAP@#$WRAP#g" "$HERE/cross-aarch64.ini.in" > "$ROOT/mesa/cross-aarch64.ini"
rm -rf "$BUILD" "$STAGE"
meson setup "$BUILD" "$MESA_SRC" --cross-file "$ROOT/mesa/cross-aarch64.ini" --prefix="$PREFIX" --libdir=lib --buildtype=release \
  -Dgallium-drivers=panfrost,zink,llvmpipe -Dvulkan-drivers=panfrost -Dvulkan-layers=device-select,overlay \
  -Dplatforms=wayland,x11 -Dglx=dri -Degl=enabled -Dgles1=disabled -Dgles2=enabled -Dopengl=true -Dgbm=enabled \
  -Dglvnd=disabled -Dllvm=enabled -Dshared-llvm=disabled -Dvideo-codecs=all \
  -Dgallium-va=disabled \
  -Dmesa-clc=system -Dprecomp-compiler=system \
  -Dbuild-tests=false -Dlmsensors=enabled -Dlibunwind=disabled -Dvalgrind=disabled -Dintel-rt=disabled \
  -Dtools=
ninja -C "$BUILD" -j"$JOBS"
DESTDIR="$STAGE" ninja -C "$BUILD" install
echo "STAGED: $STAGE$PREFIX"
