#!/usr/bin/env bash
# build_stage1_tools.sh - cross-build the Stage 1 board tools (arm64, prefix /opt/mgs-stage1).
#
# Run on the x86_64 build host:   ./build_stage1_tools.sh [step ...]      steps: fetch headers tools glmark2 vkmark demos latency package all
# Everything is built inside mgs-host:trixie via gamestack/repo/builder/run_in_builder.sh against the
# derived sysroot gamestack/sysroot-gs-bench (see build_sysroot_gs_bench.sh); override with SYSROOT_DIR.
#
# Layout (all under $W = gamestack/stage1):
#   src/<name>      pinned upstream checkouts          deps/   private Vulkan-Headers install (build-time only)
#   build/<name>    out-of-tree build dirs              stage/  DESTDIR image  ->  stage/opt/mgs-stage1
#   out/            tarball, .deps, versions
set -euo pipefail

ROOT=${ROOT:-/var/tmp/opi5p-mainline-gaming}
W=${W:-$ROOT/gamestack/stage1}
HERE=$(cd "$(dirname "$0")" && pwd)
export SYSROOT_DIR=${SYSROOT_DIR:-$ROOT/gamestack/sysroot-gs-bench}
BUILDER=${BUILDER:-$ROOT/gamestack/repo/builder/run_in_builder.sh}
WRAP=$ROOT/gamestack/repo/builder/wrappers
JOBS=${JOBS:-4}
PREFIX=/opt/mgs-stage1

[ -d "$SYSROOT_DIR/usr/include/vulkan" ] || { echo "sysroot $SYSROOT_DIR not ready" >&2; exit 1; }
mkdir -p "$W"/{src,build,stage,deps,out,cfg}

# --- toolchain files (paths are the in-container ones: /sysroot, same-path $ROOT) ---------------
cat > "$W/cfg/cross-aarch64.ini" <<EOF
[binaries]
c = ['aarch64-linux-gnu-gcc']
cpp = ['aarch64-linux-gnu-g++']
ar = 'aarch64-linux-gnu-ar'
strip = 'aarch64-linux-gnu-strip'
pkg-config = '$W/cfg/pkg-config-gsb'
cmake = 'cmake'
glslangValidator = 'glslangValidator'
wayland-scanner = '/usr/bin/wayland-scanner'

[built-in options]
c_args = ['--sysroot=/sysroot', '-O2', '-pipe', '-mcpu=cortex-a76.cortex-a55', '-isystem', '/sysroot/usr/include/aarch64-linux-gnu']
cpp_args = ['--sysroot=/sysroot', '-O2', '-pipe', '-mcpu=cortex-a76.cortex-a55', '-isystem', '/sysroot/usr/include/aarch64-linux-gnu']
c_link_args = ['--sysroot=/sysroot', '-Wl,-rpath-link,/sysroot/usr/lib/aarch64-linux-gnu', '-Wl,-rpath-link,/sysroot/lib/aarch64-linux-gnu', '-L/sysroot/usr/lib/aarch64-linux-gnu', '-Wl,-rpath,/opt/mgs-stage1/lib']
cpp_link_args = ['--sysroot=/sysroot', '-Wl,-rpath-link,/sysroot/usr/lib/aarch64-linux-gnu', '-Wl,-rpath-link,/sysroot/lib/aarch64-linux-gnu', '-L/sysroot/usr/lib/aarch64-linux-gnu', '-Wl,-rpath,/opt/mgs-stage1/lib']

[properties]
needs_exe_wrapper = true
sys_root = '/sysroot'

[host_machine]
system = 'linux'
cpu_family = 'aarch64'
cpu = 'aarch64'
endian = 'little'
EOF

# pkg-config wrapper for cmake: wayland-scanner must be the *host* (amd64) binary, not the sysroot's arm64 one.
cat > "$W/cfg/pkg-config-gsb" <<EOF
#!/bin/sh
case "\$*" in
    *wayland_scanner*wayland-scanner*|*wayland-scanner*wayland_scanner*) echo /usr/bin/wayland-scanner; exit 0 ;;
esac
exec $WRAP/aarch64-pkg-config "\$@"
EOF
chmod +x "$W/cfg/pkg-config-gsb"

cat > "$W/cfg/toolchain-aarch64.cmake" <<EOF
set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR aarch64)
set(CMAKE_SYSROOT /sysroot)
set(CMAKE_C_COMPILER aarch64-linux-gnu-gcc)
set(CMAKE_CXX_COMPILER aarch64-linux-gnu-g++)
set(CMAKE_C_FLAGS_INIT "-O2 -mcpu=cortex-a76.cortex-a55 -isystem /sysroot/usr/include/aarch64-linux-gnu")
set(CMAKE_CXX_FLAGS_INIT "-O2 -mcpu=cortex-a76.cortex-a55 -isystem /sysroot/usr/include/aarch64-linux-gnu")
set(CMAKE_EXE_LINKER_FLAGS_INIT "-Wl,-rpath-link,/sysroot/usr/lib/aarch64-linux-gnu -Wl,-rpath,/opt/mgs-stage1/lib")
set(CMAKE_SHARED_LINKER_FLAGS_INIT "-Wl,-rpath-link,/sysroot/usr/lib/aarch64-linux-gnu")
set(CMAKE_FIND_ROOT_PATH /sysroot $W/deps)
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)
set(PKG_CONFIG_EXECUTABLE $W/cfg/pkg-config-gsb)
set(CMAKE_LIBRARY_ARCHITECTURE aarch64-linux-gnu)
EOF

inb() { "$BUILDER" bash -c "set -euo pipefail; export JOBS=$JOBS W=$W PREFIX=$PREFIX; $*"; }
NINJA_J="-j$JOBS"

# Pinned upstream sources (override via env vars when reproducing another snapshot)
VULKAN_HEADERS_REPO=${VULKAN_HEADERS_REPO:-https://github.com/KhronosGroup/Vulkan-Headers.git}
VULKAN_HEADERS_REF=${VULKAN_HEADERS_REF:-b32b336a4e540ca06c830c48deee337b6f5bca20}
VULKAN_TOOLS_REPO=${VULKAN_TOOLS_REPO:-https://github.com/KhronosGroup/Vulkan-Tools.git}
VULKAN_TOOLS_REF=${VULKAN_TOOLS_REF:-4eb1dfe850835bfef494592cea78b4c2da700ef9}
GLMARK2_REPO=${GLMARK2_REPO:-https://github.com/glmark2/glmark2.git}
GLMARK2_REF=${GLMARK2_REF:-22c527cb0556f3a1ac4445aaa52cc532760928d5}
VKMARK_REPO=${VKMARK_REPO:-https://github.com/vkmark/vkmark.git}
VKMARK_REF=${VKMARK_REF:-83a128d65b1adddfacb4fa2e555a7e90817a7266}
MESA_DEMOS_REPO=${MESA_DEMOS_REPO:-https://gitlab.freedesktop.org/mesa/demos.git}
MESA_DEMOS_REF=${MESA_DEMOS_REF:-2a3b066864a71a25069c4b7fa972b16c92b872e1}

fetch_one() {
    local name=$1 repo=$2 ref=$3 dst="$W/src/$1"
    if [ ! -d "$dst/.git" ]; then
        git init "$dst"
        git -C "$dst" remote add origin "$repo"
    fi
    if ! git -C "$dst" cat-file -e "${ref}^{commit}" 2>/dev/null; then
        git -C "$dst" fetch --depth 1 origin "$ref"
    fi
    git -C "$dst" checkout --detach "$ref"
}

require_src() {
    local name=$1
    [ -d "$W/src/$name" ] || { echo "missing source $W/src/$name (run './build_stage1_tools.sh fetch' first)" >&2; exit 1; }
}

step_fetch() {
    fetch_one Vulkan-Headers "$VULKAN_HEADERS_REPO" "$VULKAN_HEADERS_REF"
    fetch_one Vulkan-Tools   "$VULKAN_TOOLS_REPO"   "$VULKAN_TOOLS_REF"
    fetch_one glmark2        "$GLMARK2_REPO"        "$GLMARK2_REF"
    fetch_one vkmark         "$VKMARK_REPO"         "$VKMARK_REF"
    fetch_one mesa-demos     "$MESA_DEMOS_REPO"     "$MESA_DEMOS_REF"
}

step_headers() {  # newer Vulkan-Headers than trixie's 1.4.309, matching vulkan-tools; build-time only
    require_src Vulkan-Headers
    inb "cmake -S $W/src/Vulkan-Headers -B $W/build/vkheaders -G Ninja -DCMAKE_INSTALL_PREFIX=$W/deps -DBUILD_TESTS=OFF && cmake --install $W/build/vkheaders"
}

step_tools() {    # vulkaninfo + vkcube(-wayland)
    require_src Vulkan-Tools
    inb "cmake -S $W/src/Vulkan-Tools -B $W/build/vktools -G Ninja \
        -DCMAKE_TOOLCHAIN_FILE=$W/cfg/toolchain-aarch64.cmake -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=$PREFIX \
        -DCMAKE_PREFIX_PATH=$W/deps -DBUILD_CUBE=ON -DBUILD_ICD=OFF -DBUILD_WSI_XCB_SUPPORT=ON -DBUILD_WSI_XLIB_SUPPORT=ON \
        -DBUILD_WSI_WAYLAND_SUPPORT=ON -DBUILD_WSI_DIRECTFB_SUPPORT=OFF \
        && cmake --build $W/build/vktools $NINJA_J && DESTDIR=$W/stage cmake --install $W/build/vktools"
}

step_glmark2() {
    require_src glmark2
    inb "rm -rf $W/build/glmark2 && meson setup $W/build/glmark2 $W/src/glmark2 --cross-file $W/cfg/cross-aarch64.ini \
        --prefix=$PREFIX --buildtype=release -Dflavors=wayland-gl,wayland-glesv2,drm-gl,drm-glesv2 \
        && ninja -C $W/build/glmark2 $NINJA_J && DESTDIR=$W/stage meson install -C $W/build/glmark2 --no-rebuild"
}

step_vkmark() {
    require_src vkmark
    inb "rm -rf $W/build/vkmark && meson setup $W/build/vkmark $W/src/vkmark --cross-file $W/cfg/cross-aarch64.ini \
        --prefix=$PREFIX --buildtype=release -Dxcb=false -Dwayland=true -Dkms=true \
        && ninja -C $W/build/vkmark $NINJA_J && DESTDIR=$W/stage meson install -C $W/build/vkmark --no-rebuild"
}

step_demos() {    # eglinfo, glxinfo, es2gears_wayland
    require_src mesa-demos
    inb "rm -rf $W/build/demos && meson setup $W/build/demos $W/src/mesa-demos --cross-file $W/cfg/cross-aarch64.ini \
        --prefix=$PREFIX --buildtype=release -Dwayland=enabled -Dx11=enabled -Degl=enabled -Dgles2=enabled -Dgles1=disabled \
        -Dosmesa=disabled -Dglut=disabled -Dvulkan=disabled -Dwith-system-data-files=false \
        && ninja -C $W/build/demos $NINJA_J && DESTDIR=$W/stage meson install -C $W/build/demos --no-rebuild"
}

step_latency() {
    inb "mkdir -p $W/stage$PREFIX/bin && aarch64-linux-gnu-gcc --sysroot=/sysroot -O2 -mcpu=cortex-a76.cortex-a55 -Wall -Wextra \
        -I$W/deps/include -I$HERE -o $W/stage$PREFIX/bin/vk_submit_latency $HERE/vk_submit_latency.c -ldl \
        && aarch64-linux-gnu-strip $W/stage$PREFIX/bin/vk_submit_latency"
}

step_package() {
    local pkg=$W/out/pkg out=$W/out ver_file=$W/out/VERSIONS.txt
    rm -rf "$pkg"; mkdir -p "$pkg"
    mkdir -p "$pkg/opt" && cp -a "$W/stage$PREFIX" "$pkg/opt/"
    local d=$pkg/opt/mgs-stage1
    install -m 0755 "$HERE/run_stage1_gpu_bench.sh" "$d/bin/run_stage1_gpu_bench.sh"
    install -m 0644 "$HERE/README.md" "$d/README.md"
    rm -rf "$d/share/man" "$d/share/applications" "$d/share/icons"
    # trim: keep GL/EGL/Vulkan demos relevant to GPU bring-up, drop X11-only toys
    ( cd "$d/bin" && rm -f glxcontexts glxdemo glxgears_fbconfig glxgears_pixmap glxheads glxpbdemo glxpixmap glxsnoop \
        glxswapcontrol manywin multictx offset overlay pbdemo pbinfo shape sharedtex sharedtex_mt texture_from_pixmap \
        wincopy xfont xrotfontdemo glsync glthreads )
    {
        echo "# stage1 tools - built $(date -u +%FT%TZ) on $(hostname), prefix $PREFIX"
        for r in glmark2 vkmark Vulkan-Headers Vulkan-Tools mesa-demos; do
            echo "$r $(git -C "$W/src/$r" describe --tags --always 2>/dev/null) $(git -C "$W/src/$r" rev-parse HEAD)"
        done
        echo "vk_submit_latency 1.0 (this repo)"
        echo "sysroot: $(basename "$SYSROOT_DIR") (Debian trixie arm64)"
    } > "$ver_file"
    cp "$ver_file" "$d/VERSIONS.txt"
    cat > "$W/cfg/strip_elf.sh" <<'STRIPEOF'
#!/bin/sh
# strip every aarch64 ELF below $1
find "$1" -type f | while read -r f; do
    file -b "$f" | grep -q 'ELF 64-bit.*ARM aarch64' && aarch64-linux-gnu-strip --strip-unneeded "$f"
done
exit 0
STRIPEOF
    chmod +x "$W/cfg/strip_elf.sh"
    inb "$W/cfg/strip_elf.sh $d"
    # runtime deps: DT_NEEDED -> Debian package; plus libs that are dlopen()ed / exec'ed
    # The shared runtime_deps.sh looks libs up under /sysroot/lib/..., which dpkg -S does not know on a usrmerged
    # trixie sysroot (db records /usr/lib/...). Use a patched private copy that only searches usr/lib.
    # shellcheck disable=SC2016
    sed 's|find "$SR/lib/aarch64-linux-gnu" "$SR/usr/lib/aarch64-linux-gnu"|find "$SR/usr/lib/aarch64-linux-gnu"|' \
        "$ROOT/gamestack/repo/builder/runtime_deps.sh" > "$W/cfg/runtime_deps.sh"
    chmod +x "$W/cfg/runtime_deps.sh"
    inb "$W/cfg/runtime_deps.sh $d /sysroot > $out/stage1-tools-arm64.deps.auto"
    { cat "$out/stage1-tools-arm64.deps.auto"; printf '%s\n' libvulkan1 libwayland-client0 libwayland-egl1 libegl1 libgles2 libgl1 libdrm2 libgbm1 time; } \
        | grep -v '^libc6' | sort -u > "$out/stage1-tools-arm64.deps"
    rm -f "$out/stage1-tools-arm64.deps.auto"
    inb "tar -C $pkg --owner=0 --group=0 -cf - opt | zstd -19 -T$JOBS -q -f -o $out/stage1-tools-arm64.tar.zst"
    ( cd "$out" && sha256sum stage1-tools-arm64.tar.zst stage1-tools-arm64.deps )
}

STEPS=("$@"); [ ${#STEPS[@]} -gt 0 ] || STEPS=(all)
for s in "${STEPS[@]}"; do
    case "$s" in
        all) for x in fetch headers tools glmark2 vkmark demos latency package; do "step_$x"; done ;;
        fetch|headers|tools|glmark2|vkmark|demos|latency|package) "step_$s" ;;
        *) echo "unknown step $s" >&2; exit 2 ;;
    esac
done
