#!/usr/bin/env bash
# Cross-build PPSSPPHeadless (Vulkan offscreen) for aarch64.
# NOTE: -DHEADLESS_CROSS=ON must NOT be used: Headless.cpp then rejects every hardware backend
# ("Headless graphics context creation is not supported on this platform"), so SDL3 is required.
# Run via: SYSROOT_DIR=.../sysroot-gs-games builder/run_in_builder.sh <this>
. "$(dirname "$0")/common.sh"
VER=${PPSSPP_VER:-2.0.2}
SRC=$W/src/ppsspp-$VER
B=$W/build/ppsspp
rm -rf "$B"
cmake -S "$SRC" -B "$B" -G Ninja \
  -DCMAKE_TOOLCHAIN_FILE="$HERE_BUILD/toolchain-aarch64.cmake" \
  -DCMAKE_BUILD_TYPE=Release -DHEADLESS=ON \
  -DUSING_X11_VULKAN=OFF \
  -DUSE_DISCORD=OFF -DUSE_MINIUPNPC=OFF -DUNITTEST=OFF -DATLAS_TOOL=OFF -DUSE_CCACHE=ON
ninja -C "$B" -j"$JOBS" PPSSPPHeadless
install -D -m0755 "$B/PPSSPPHeadless" "$STAGE$PREFIX/bin/PPSSPPHeadless"
aarch64-linux-gnu-strip --strip-unneeded "$STAGE$PREFIX/bin/PPSSPPHeadless"
file "$STAGE$PREFIX/bin/PPSSPPHeadless"
