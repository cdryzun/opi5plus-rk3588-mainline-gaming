#!/usr/bin/env bash
# Run on the x86_64 build host:  stage3/scripts/run_in_emu.sh bash stage3/scripts/build_fex.sh
# Cross-builds FEX-Emu (clang/lld, aarch64) incl. 64-bit Vulkan/Wayland/X11/drm/GL/EGL/alsa thunks
# (host libs aarch64, guest libs x86_64). 32-bit guest/host thunks are skipped (-DSKIP_THUNKS_32=ON)
# because our board uses a pure x86-64 EROFS RootFS and pure 64-bit Wine.
set -euo pipefail
R=${ROOT:-/var/tmp/opi5p-mainline-gaming}
S3=${S3:-$R/gamestack/stage3}
SRC=$S3/src/FEX; B=$S3/build/fex; STAGE=$S3/stage/fex; JOBS=${JOBS:-3}
CLEAN=${CLEAN:-1}
DEVROOT=${DEVROOT:-$S3/deps/x86-devroot}      # x86-64 dev sysroot from x86-assets (fex-devroot-x86_64.tar.zst)
if [ ! -d "$DEVROOT/usr/include" ]; then
  mkdir -p "$DEVROOT"; zstd -dc "$S3/x86/out/fex-devroot-x86_64.tar.zst" | tar -x -C "$DEVROOT"
fi
export SYSROOT=${SYSROOT:-/sysroot}
export X86_DEV_ROOTFS="$DEVROOT"
# Let binfmt_misc qemu-aarch64 run the cross-compiled aarch64 thunkgen inside ExternalProject GuestLibs
export QEMU_LD_PREFIX="$SYSROOT"
export QEMU_SET_ENV="LD_LIBRARY_PATH=$SYSROOT/usr/lib/llvm-19/lib:$SYSROOT/usr/lib/aarch64-linux-gnu:$SYSROOT/lib/aarch64-linux-gnu"

# Idempotent patch: add SKIP_THUNKS_32 guard for 32-bit i686 thunks (pure 64-bit target).
python3 - "$SRC/CMakeLists.txt" "$SRC/ThunkLibs/HostLibs/CMakeLists.txt" <<'PYEOF'
import sys
p1, p2 = sys.argv[1], sys.argv[2]
s1 = open(p1).read()
if "SKIP_THUNKS_32" not in s1:
    s1 = s1.replace(
        "  ExternalProject_Add(guest-libs-32\n",
        "  option(SKIP_THUNKS_32 \"Skip 32-bit guest/host thunks\" OFF)\n  if (NOT SKIP_THUNKS_32)\n  ExternalProject_Add(guest-libs-32\n", 1
    ).replace(
        "    DEPENDS thunkgen)\n\n  install(\n    CODE \"message(\\\"-- Installing: guest-libs\\\")\"",
        "    DEPENDS thunkgen)\n  endif()\n\n  install(\n    CODE \"message(\\\"-- Installing: guest-libs\\\")\"", 1
    ).replace(
        "  install(\n    CODE \"message(\\\"-- Installing: guest-libs-32\\\")\"",
        "  if (NOT SKIP_THUNKS_32)\n  install(\n    CODE \"message(\\\"-- Installing: guest-libs-32\\\")\"", 1
    ).replace(
        "  add_custom_target(uninstall_guest-libs\n",
        "  endif()\n\n  add_custom_target(uninstall_guest-libs\n", 1
    ).replace(
        "  add_custom_target(uninstall_guest-libs-32\n",
        "  if (NOT SKIP_THUNKS_32)\n  add_custom_target(uninstall_guest-libs-32\n", 1
    ).replace(
        "  add_dependencies(uninstall uninstall_guest-libs)\n",
        "  endif()\n\n  add_dependencies(uninstall uninstall_guest-libs)\n", 1
    ).replace(
        "  add_dependencies(uninstall uninstall_guest-libs-32)\n",
        "  if (NOT SKIP_THUNKS_32)\n  add_dependencies(uninstall uninstall_guest-libs-32)\n  endif()\n", 1
    )
    open(p1, "w").write(s1)
s2 = open(p2).read()
if "SKIP_THUNKS_32" not in s2:
    s2 = s2.replace(
        'set(BITNESS_LIST "32;64")',
        'if (SKIP_THUNKS_32)\n  set(BITNESS_LIST "64")\nelse()\n  set(BITNESS_LIST "32;64")\nendif()', 1
    )
    open(p2, "w").write(s2)
PYEOF

if [ "$CLEAN" = "1" ]; then rm -rf "$B"; fi
rm -rf "$STAGE"; mkdir -p "$B" "$STAGE"
cmake -S "$SRC" -B "$B" -G Ninja --toolchain "$SRC/Data/CMake/toolchain_aarch64.cmake" \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/opt/mgs-stage3 \
  -DBUILD_FEXCONFIG=OFF -DBUILD_TESTING=OFF -DENABLE_LTO=${LTO:-ON} -DENABLE_CCACHE=OFF -DCMAKE_CXX_SCAN_FOR_MODULES=OFF \
  -DENABLE_OFFLINE_TELEMETRY=OFF \
  -DCLANG_RESOURCE_DIR="$SYSROOT/usr/lib/llvm-19/lib/clang/19" \
  -DCMAKE_CROSSCOMPILING_EMULATOR="/usr/bin/qemu-aarch64-static;-L;$SYSROOT;-E;LD_LIBRARY_PATH=$SYSROOT/usr/lib/llvm-19/lib:$SYSROOT/usr/lib/aarch64-linux-gnu:$SYSROOT/lib/aarch64-linux-gnu" \
  -DClang_DIR="$SYSROOT/usr/lib/llvm-19/lib/cmake/clang" -DLLVM_DIR="$SYSROOT/usr/lib/llvm-19/lib/cmake/llvm" \
  -DBUILD_THUNKS=ON -DENABLE_CLANG_THUNKS=ON -DSKIP_THUNKS_32=ON \
  -DX86_64_TOOLCHAIN_FILE="$(cd "$(dirname "$0")/.." && pwd)/cmake/fex-x86_64-toolchain.cmake" \
  -DX86_DEV_ROOTFS="$DEVROOT" \
  -DCMAKE_C_FLAGS="-mcpu=cortex-a76" -DCMAKE_CXX_FLAGS="-mcpu=cortex-a76" \
  "$@"
cmake --build "$B" -j"$JOBS"
DESTDIR="$STAGE" cmake --install "$B"
find "$STAGE" -type f | sed "s#$STAGE##" | head -80; du -sh "$STAGE"
