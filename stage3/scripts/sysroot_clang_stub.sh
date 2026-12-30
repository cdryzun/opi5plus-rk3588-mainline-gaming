#!/usr/bin/env bash
# Run on the x86_64 build host (not in a container). FEX's thunkgen needs find_package(Clang) for the *target* (aarch64) libs.
# The arm64 sysroot has libclang*.a / libclang-cpp but not clang-19's CMake package: copy the arch-independent
# ClangConfig/Targets from the host image and stub the (unused) imported tool executables.
set -euo pipefail
S=${SYSROOT_DIR:-/var/tmp/opi5p-mainline-gaming/gamestack/sysroot-gs-emu}; P=$S/usr/lib/llvm-19
docker run --rm mgs-host-emu:trixie tar -C /usr/lib/llvm-19/lib/cmake -c clang | tar -x -C "$P/lib/cmake"
mkdir -p "$P/bin"
grep -o '_IMPORT_PREFIX}/[A-Za-z0-9_./+-]*' "$P/lib/cmake/clang/ClangTargets-relwithdebinfo.cmake" | sort -u | sed "s#_IMPORT_PREFIX}#$P#" \
 | while read -r f; do [ -e "$f" ] || { mkdir -p "$(dirname "$f")"; : > "$f"; chmod +x "$f"; }; done
echo "clang cmake package stubbed in $P"
