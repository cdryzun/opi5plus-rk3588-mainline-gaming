#!/usr/bin/env bash
# Run on the x86_64 build host (derived sysroot with Xtst/Xres/Xmu/libdecor -dev):
#   stage3/scripts/run_in_emu.sh bash stage3/scripts/build_gamescope.sh   (needs hwdata on the host side)
# Gamescope is built WITHOUT the DRM backend (Valve gamescope issue #2070) - only the Wayland (and implicit X11/Xwayland) paths exist.
set -euo pipefail
R=${ROOT:-/var/tmp/opi5p-mainline-gaming}
S3=${S3:-$R/gamestack/stage3}
SRC=$S3/src/gamescope; B=$S3/build/gamescope; STAGE=$S3/stage/gamescope; JOBS=${JOBS:-4}
WRAP=$R/gamestack/repo/builder/wrappers
SR=${SYSROOT:-/sysroot}
mkdir -p "$S3/build" "$STAGE"; rm -rf "$B" "$STAGE"; mkdir -p "$STAGE"
# Strip the cross sysroot prefix from runtime-only pkg-config path variables so the installed
# Gamescope binary looks up /usr/bin/Xwayland and /usr/share/X11/xkb on the target board.
GS_PKGCFG="$S3/build/gamescope-pkg-config"
cat > "$GS_PKGCFG" <<EOF
#!/bin/sh
SR="\${SYSROOT:-$SR}"
out=\$("$WRAP/aarch64-pkg-config" "\$@") || exit \$?
case "\$*" in
  *--variable=xwayland*|*--variable=xkb_base*|*--variable=xkb_extra_path*)
    printf '%s\n' "\$out" | sed "s#^\$SR/#/#"
    ;;
  *)
    printf '%s\n' "\$out"
    ;;
esac
EOF
chmod +x "$GS_PKGCFG"
sed -e "s#@SYSROOT@#$SR#g" -e "s#@WRAP@/aarch64-pkg-config#$GS_PKGCFG#g" -e "s#@WRAP@#$WRAP#g" \
  "$R/gamestack/repo/mesa/cross-aarch64.ini.in" > "$S3/build/cross-gamescope.ini"
# Gamescope 3.17 WSI layer needs Vulkan-Headers >= 1.4.335; trixie only ships 1.4.309 -> use the headers
# vendored by FEX (External/Vulkan-Headers, 1.4.362) via a leading -isystem. (headers only; ABI is stable)
VKH=$S3/src/FEX/External/Vulkan-Headers/include
sed -i "s#'-O2', '-pipe'#'-isystem', '$VKH', '-O2', '-pipe'#" "$S3/build/cross-gamescope.ini"
# (wayland 1.24 itself: scripts/build_wayland_deps.sh, installed into the derived sysroot)
# wlroots 0.20 needs wayland>=1.24, libdrm>=2.4.129, xkbcommon>=1.8, wayland-protocols>=1.47 (trixie: 1.23/2.4.124/1.7/1.44)
# -> pin top-level wraps (nested wraps of wlroots are not picked up) and force them for the whole tree.
cp "$(dirname "$0")"/../wraps/*.wrap "$SRC/subprojects/"
# Absolute RUNPATH: the install prefix on the board is fixed (/opt/mgs-stage3); keeps one libwayland-client copy per process.
sed -i "s#'-Wl,-rpath-link,#'-Wl,-rpath,/opt/mgs-stage3/lib/aarch64-linux-gnu', '-Wl,-rpath-link,#g" "$S3/build/cross-gamescope.ini"
# hdmi.h only includes the libdrm hdr structs when the DRM backend is on; with a modern libdrm (2.4.132 subproject)
# drm_mode.h always defines them -> redefinition. Always take them from drm_mode.h (idempotent).
sed -i 's/^#if HAVE_DRM$/#if HAVE_DRM || 1/' "$SRC/src/hdmi.h"
# wlserver.cpp's touchscreen->connector heuristic uses libinput/udev unconditionally but only includes the headers
# when HAVE_DRM -> include them always (drm backend is off). Idempotent.
python3 - "$SRC/src/wlserver.cpp" <<'PYEOF'
import sys
p = sys.argv[1]; s = open(p).read()
old = "#if HAVE_DRM\n#include <wlr/backend/libinput.h>\n#endif\n"
new = "#include <wlr/backend/libinput.h>\n#include <libinput.h>\n#include <libudev.h>\n"
if old in s: open(p, "w").write(s.replace(old, new, 1))
PYEOF
# Link fix: DRM-owned globals referenced by non-DRM code -> stub TU, only added in the no-DRM branch of src/meson.build. Idempotent.
cp "$(dirname "$0")/../patches/NoDRMStubs.cpp" "$SRC/src/Backends/NoDRMStubs.cpp"
python3 - "$SRC/src/meson.build" <<'PYEOF'
import sys
p = sys.argv[1]; s = open(p).read()
old = "else\n  liftoff_dep = dependency('', required: false)\nendif\n"
new = "else\n  liftoff_dep = dependency('', required: false)\n  src += 'Backends/NoDRMStubs.cpp'\nendif\n"
if "NoDRMStubs" not in s and old in s: open(p, "w").write(s.replace(old, new, 1))
PYEOF
# meson `subproject('glm'|'stb')` wraps are git wraps: fetch once (needs network).
( cd "$SRC" && meson subprojects download glm stb 2>&1 | tail -3 ) || true
export PKG_CONFIG_LIBDIR="$SR/usr/lib/aarch64-linux-gnu/pkgconfig:$SR/usr/lib/pkgconfig:$SR/usr/share/pkgconfig"
NAT=$S3/deps/native   # wayland-scanner 1.24 (native) from build_wayland_deps.sh
cat > "$S3/build/native-gamescope.ini" <<EON
[built-in options]
pkg_config_path = ['$NAT/lib/x86_64-linux-gnu/pkgconfig', '$NAT/lib/pkgconfig', '$NAT/share/pkgconfig']
[binaries]
wayland-scanner = '$NAT/bin/wayland-scanner'
EON
meson setup "$B" "$SRC" --cross-file "$S3/build/cross-gamescope.ini" --native-file "$S3/build/native-gamescope.ini" \
  --prefix /opt/mgs-stage3 --libdir lib/aarch64-linux-gnu --buildtype release -Db_ndebug=true -Dstrip=true \
  -Ddrm_backend=disabled -Dsdl2_backend=disabled -Dpipewire=disabled -Dinput_emulation=disabled \
  -Davif_screenshots=disabled -Denable_openvr_support=false -Dbenchmark=disabled -Drt_cap=enabled \
  -Dforce_fallback_for=libliftoff,vkroots,wayland-protocols,libdrm,libxkbcommon,xkbcommon,pixman-1 \
    -Dpixman:default_library=static -Dpixman:tests=disabled -Dpixman:demos=disabled -Dpixman:gtk=disabled -Dpixman:libpng=disabled -Dpixman:openmp=disabled -Dlibdrm:default_library=static -Dlibdrm:auto_features=disabled -Dlibdrm:tests=false \
  -Dlibxkbcommon:default_library=static -Dlibxkbcommon:enable-tools=false -Dlibxkbcommon:enable-x11=false \
  -Dlibxkbcommon:enable-docs=false -Dlibxkbcommon:enable-xkbregistry=false -Dlibxkbcommon:enable-wayland=false \
  -Dlibxkbcommon:xkb-config-root=/usr/share/X11/xkb -Dlibxkbcommon:xkb-config-extra-path=/etc/xkb \
  -Dlibxkbcommon:x-locale-root=/usr/share/X11/locale \
  -Denable_tests=false -Denable_zenity=false -Denable_gamescope_wsi_layer=true \
  "$@"
meson compile -C "$B" -j"$JOBS"
DESTDIR="$STAGE" meson install -C "$B" --no-rebuild
if grep -raF "$SR/usr/bin/Xwayland" "$STAGE" >/dev/null || grep -raF "$SR/usr/share/X11/xkb" "$STAGE" >/dev/null; then
  echo "error: staged Gamescope artifacts still embed build sysroot runtime paths ($SR/usr/...)" >&2
  grep -rlaF "$SR/usr/" "$STAGE" >&2 || true
  exit 1
fi
find "$STAGE" -type f | head -60; du -sh "$STAGE"
