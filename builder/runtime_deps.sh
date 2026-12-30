#!/usr/bin/env bash
# Usage (on the x86_64 build host): runtime_deps.sh <staged-dir> [sysroot]
# Prints Debian trixie arm64 runtime package names needed by every aarch64 ELF under <staged-dir>
# (DT_NEEDED -> owning package in the sysroot dpkg db, usrmerge-safe).
set -euo pipefail
D=${1:?staged dir}
SR=${2:-/var/tmp/opi5p-mainline-gaming/gamestack/sysroot-arm64}
READELF=$(command -v aarch64-linux-gnu-readelf || command -v readelf)
# Collect all SONAMEs provided inside <staged-dir> itself so internal libs aren't reported as external deps.
INTERNAL_FILE=$(mktemp)
trap 'rm -f "$INTERNAL_FILE"' EXIT
find "$D" -type f -o -type l | while read -r f; do basename "$f"; done | sort -u > "$INTERNAL_FILE"

find "$D" -type f \( -name '*.so*' -o -perm -u+x \) -print0 \
  | xargs -0 -r file 2>/dev/null \
  | grep 'ELF 64-bit.*ARM aarch64' \
  | cut -d: -f1 \
  | while read -r f; do
      "$READELF" -d "$f" 2>/dev/null | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p'
    done \
  | sort -u \
  | while read -r so; do
      grep -Fxq "$so" "$INTERNAL_FILE" && continue
      p=$(find "$SR/usr/lib/aarch64-linux-gnu" "$SR/lib/aarch64-linux-gnu" "$SR/usr/lib" -maxdepth 1 \( -type f -o -type l \) -name "$so" 2>/dev/null | head -1)
      if [ -z "$p" ]; then
        echo "UNRESOLVED:$so" >&2
        continue
      fi
      rel="${p#$SR}"
      pkg=$(dpkg --admindir="$SR/var/lib/dpkg" -S "$rel" 2>/dev/null | head -1 | cut -d: -f1 || true)
      if [ -z "$pkg" ]; then
        alt="${rel#/usr}"
        [ "$alt" = "$rel" ] && alt="/usr$rel"
        pkg=$(dpkg --admindir="$SR/var/lib/dpkg" -S "$alt" 2>/dev/null | head -1 | cut -d: -f1 || true)
      fi
      if [ -z "$pkg" ]; then
        echo "UNOWNED:$rel" >&2
      else
        echo "$pkg"
      fi
    done \
  | sort -u
