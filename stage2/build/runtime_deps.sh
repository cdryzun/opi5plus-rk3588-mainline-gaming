#!/usr/bin/env bash
# Private copy of builder/runtime_deps.sh with a usr-merge fix: dpkg -S needs the path as recorded
# in the package (/lib/... vs /usr/lib/...), so both spellings are tried.
# Usage: runtime_deps.sh <staged-dir> [sysroot]  -> Debian arm64 package names on stdout
set -euo pipefail
D=${1:?staged dir}; SR=${2:-/sysroot}
find "$D" -type f \( -name '*.so*' -o -perm -u+x \) -print0 | xargs -0 -r file 2>/dev/null | grep 'ELF 64-bit.*ARM aarch64' | cut -d: -f1 \
 | while read -r f; do aarch64-linux-gnu-readelf -d "$f" 2>/dev/null | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p'; done | sort -u \
 | while read -r so; do
     [ -e "$D/lib/$so" ] && continue
     [ -e "$D/$so" ] && continue
     p=""
     for dir in usr/lib/aarch64-linux-gnu lib/aarch64-linux-gnu; do
       [ -e "$SR/$dir/$so" ] && { p=$dir/$so; break; }
     done
     [ -z "$p" ] && { echo "UNRESOLVED:$so" >&2; continue; }
     pkg=""
     for cand in "/$p" "/usr/$p" "/${p#usr/}"; do
       pkg=$(dpkg --admindir="$SR/var/lib/dpkg" -S "$cand" 2>/dev/null | cut -d: -f1 | head -1 || true)
       [ -n "$pkg" ] && break
     done
     [ -n "$pkg" ] && echo "$pkg" || echo "UNRESOLVED-PKG:$so" >&2
   done | sort -u
