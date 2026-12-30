#!/usr/bin/env bash
# Run on the x86_64 build host:  builder/run_in_builder.sh stage3/scripts/build_box64.sh
# Cross-builds Box64 (RK3588 tuned, ARM dynarec) with the Debian cross glibc (no -dev sysroot needed).
set -euo pipefail
R=${ROOT:-/var/tmp/opi5p-mainline-gaming}
S3=${S3:-$R/gamestack/stage3}
SRC=$S3/src/box64; B=$S3/build/box64; STAGE=$S3/stage/box64; JOBS=${JOBS:-4}
export SYSROOT=none
rm -rf "$B" "$STAGE"; mkdir -p "$B" "$STAGE"
cmake -S "$SRC" -B "$B" -G Ninja \
  -DCMAKE_TOOLCHAIN_FILE="$(cd "$(dirname "$0")/.." && pwd)/cmake/aarch64-toolchain.cmake" \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/opt/mgs-stage3 \
  -DRK3588=ON -DARM_DYNAREC=ON -DNO_CONF_INSTALL=ON -DNOGIT=ON \
  -DCMAKE_C_FLAGS="-mcpu=cortex-a76.cortex-a55"
cmake --build "$B" -j"$JOBS"
DESTDIR="$STAGE" cmake --install "$B"
aarch64-linux-gnu-strip --strip-unneeded "$STAGE/opt/mgs-stage3/bin/box64" || true
find "$STAGE" -type f | head -50; du -sh "$STAGE"
