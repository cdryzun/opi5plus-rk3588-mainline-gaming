#!/usr/bin/env bash
# Cross-build SuperTuxKart 1.5 for aarch64 (GLES2 renderer + Vulkan "ge" renderer via shaderc).
# Run via: SYSROOT_DIR=.../sysroot-gs-games builder/run_in_builder.sh <this>
. "$(dirname "$0")/common.sh"
VER=${STK_VER:-1.5}
SRC=$W/src/SuperTuxKart-$VER-src
B=$W/build/stk
rm -rf "$B"
cmake -S "$SRC" -B "$B" -G Ninja \
  -DCMAKE_TOOLCHAIN_FILE="$HERE_BUILD/toolchain-aarch64.cmake" \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$PREFIX/stk-install" \
  -DBUILD_RECORDER=OFF -DUSE_WIIUSE=OFF -DUSE_GLES2=ON -DCHECK_ASSETS=OFF \
  -DUSE_SYSTEM_ENET=ON -DUSE_SYSTEM_MCPP=ON -DUSE_SYSTEM_SQUISH=ON -DUSE_SQLITE3=ON \
  -DNO_SHADERC=OFF -DUSE_SWITCH=OFF -DSERVER_ONLY=OFF
ninja -C "$B" -j"$JOBS" supertuxkart
install -D -m0755 "$B/bin/supertuxkart" "$STAGE$PREFIX/bin/supertuxkart"
aarch64-linux-gnu-strip --strip-unneeded "$STAGE$PREFIX/bin/supertuxkart"
file "$STAGE$PREFIX/bin/supertuxkart"
