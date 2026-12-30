#!/usr/bin/env bash
# Inside mgs-host:trixie. Trixie's wayland-scanner (1.23) rejects the `frozen` attribute used by wayland-protocols >= 1.45
# (Mesa wraps wayland-protocols 1.49). Build a current native wayland-scanner into host-tools/wayland.
set -euo pipefail
ROOT=${ROOT:-/var/tmp/opi5p-mainline-gaming}; V=${WAYLAND_VERSION:-1.26.0}
D=$ROOT/gamestack/src/wayland-$V; P=$ROOT/gamestack/host-tools/wayland
[ -x "$P/bin/wayland-scanner" ] && exit 0
[ -d "$D" ] || git clone --depth 1 --branch "$V" https://gitlab.freedesktop.org/wayland/wayland.git "$D"
meson setup "$D/build-host" "$D" --prefix="$P" -Dlibraries=false -Dscanner=true -Dtests=false -Ddocumentation=false -Ddtd_validation=false
ninja -C "$D/build-host" install
"$P/bin/wayland-scanner" --version
