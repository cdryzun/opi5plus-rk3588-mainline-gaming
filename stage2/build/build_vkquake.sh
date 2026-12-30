#!/usr/bin/env bash
# Cross-build vkQuake (SDL2 + Vulkan) for aarch64. Run via: SYSROOT_DIR=.../sysroot-gs-games builder/run_in_builder.sh <this>
. "$(dirname "$0")/common.sh"
# vkQuake needs spirv-opt/glslang newer than Debian trixie (LunarG SDK 1.4.370.0 x86_64 tools, see README).
export PATH=$W/host-sdk:$PATH
VER=${VKQUAKE_VER:-1.38.0}
SRC=$W/src/vkQuake-$VER
B=$W/build/vkquake
CROSS=$(mk_meson_cross)
rm -rf "$B"
meson setup "$B" "$SRC" --cross-file "$CROSS" --prefix="$PREFIX" --libdir=lib --buildtype=release \
  -Duse_sdl3=disabled -Dmp3_lib=mpg123 -Dvorbis_lib=vorbis -Ddo_userdirs=disabled
ninja -C "$B" -j"$JOBS"
install -D -m0755 "$B/vkquake" "$STAGE$PREFIX/bin/vkquake"
aarch64-linux-gnu-strip --strip-unneeded "$STAGE$PREFIX/bin/vkquake"
file "$STAGE$PREFIX/bin/vkquake"
