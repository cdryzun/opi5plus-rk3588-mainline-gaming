#!/usr/bin/env bash
# Run on the x86_64 build host inside the builder container (needs a WRITABLE derived sysroot, so it is mounted rw by hand):
#   docker run ... -v $SYSROOT_DIR:/sysroot ... mgs-host-emu:trixie bash stage3/scripts/build_wayland_deps.sh
# wlroots 0.20 (Gamescope 3.17) needs wayland>=1.24; trixie has 1.23.1. Meson cannot cross-build the `wayland`
# subproject (it needs a native copy of itself -> "Recursive include of subprojects"), so: native scanner + cross libs,
# installed over the derived sysroot (/usr prefix). The runtime libs are shipped inside the stage3 tarball.
set -euo pipefail
R=${ROOT:-/var/tmp/opi5p-mainline-gaming}
S3=${S3:-$R/gamestack/stage3}
SR=${SYSROOT:-/sysroot}
WAYLAND_TAG=${WAYLAND_TAG:-1.24.0}
SRC=$S3/src/wayland-$WAYLAND_TAG
[ -d "$SRC" ] || git clone --depth 1 --branch "$WAYLAND_TAG" https://gitlab.freedesktop.org/wayland/wayland.git "$SRC"
NAT=$S3/deps/native
rm -rf "$S3/build/wayland-native" "$S3/build/wayland-cross"
meson setup "$S3/build/wayland-native" "$SRC" --prefix "$NAT" -Dlibraries=false -Dscanner=true -Ddocumentation=false -Dtests=false -Ddtd_validation=false
meson install -C "$S3/build/wayland-native"
sed -e "s#@SYSROOT@#$SR#g" -e "s#@WRAP@#$R/gamestack/repo/builder/wrappers#g" "$R/gamestack/repo/mesa/cross-aarch64.ini.in" > "$S3/build/cross-wayland.ini"
# native lookups (wayland-scanner): meson ignores PKG_CONFIG_PATH in cross builds -> native file
cat > "$S3/build/native-wayland.ini" <<EON
[built-in options]
pkg_config_path = ['$NAT/lib/x86_64-linux-gnu/pkgconfig', '$NAT/lib/pkgconfig', '$NAT/share/pkgconfig']
EON
meson setup "$S3/build/wayland-cross" "$SRC" --cross-file "$S3/build/cross-wayland.ini" --native-file "$S3/build/native-wayland.ini" \
  --prefix /usr --libdir lib/aarch64-linux-gnu --buildtype release \
  -Dlibraries=true -Dscanner=false -Ddocumentation=false -Dtests=false -Ddtd_validation=false
meson compile -C "$S3/build/wayland-cross"
DESTDIR="$SR" meson install -C "$S3/build/wayland-cross"
grep -m1 Version "$SR/usr/lib/aarch64-linux-gnu/pkgconfig/wayland-server.pc"
# build-time stand-in for xwayland.pc (wlroots xwayland support probes it)
install -D -m644 "$(dirname "$0")/xwayland.pc" "$SR/usr/share/pkgconfig/xwayland.pc"
