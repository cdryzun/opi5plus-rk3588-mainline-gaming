#!/usr/bin/env bash
# Run on the x86_64 build host inside the emu container:  stage3/scripts/run_in_emu.sh bash stage3/scripts/package_stage3.sh
# Builds stage3-gamescope-box64-fex-arm64.tar.zst (+ .deps) from stage/{box64,gamescope,fex}. Prefix: /opt/mgs-stage3.
set -euo pipefail
R=${ROOT:-/var/tmp/opi5p-mainline-gaming}
S3=${S3:-$R/gamestack/stage3}
SR=${SYSROOT:-/sysroot}
OUTD=${OUTD:-$S3/out}; mkdir -p "$OUTD"
PKG=$S3/stage/pkg; P=$PKG/opt/mgs-stage3
rm -rf "$PKG"; mkdir -p "$P"/{bin,lib/aarch64-linux-gnu,share/doc/mgs-stage3}

cp -a "$S3"/stage/box64/opt/mgs-stage3/. "$P"/
mkdir -p "$P/lib/box64-x86_64-linux-gnu"
cp -a "$S3"/stage/box64/usr/lib/box64-x86_64-linux-gnu/. "$P/lib/box64-x86_64-linux-gnu/"
rm -rf "$P/share/applications" "$P/bin/box64-configurator" "$P/bin/box64-python" "$P/share/box64"

cp -a "$S3"/stage/gamescope/opt/mgs-stage3/. "$P"/
cp -a "$S3"/stage/fex/opt/mgs-stage3/. "$P"/
# FEX 2612 installs main binary as `FEX`; keep compatibility symlink `FEXInterpreter -> FEX`.
ln -sf FEX "$P/bin/FEXInterpreter"

# Drop build-time leftovers from static subprojects and headers/manpages
rm -rf "$P/include" "$P/share/wayland-protocols" "$P/share/pkgconfig" "$P/share/libdrm" \
       "$P/lib/aarch64-linux-gnu/pkgconfig" "$P/share/man" "$P/share/doc/fex-emu" \
       "$P"/lib/aarch64-linux-gnu/*.a "$P/bin/CodeSizeValidation" "$P/bin/FEXOfflineCompiler"

# libwayland 1.24.0 (Gamescope/wlroots 0.20 need >= 1.24; trixie ships 1.23.1). Copy 1.24.0 only.
for l in client server cursor; do
  cp -a "$SR/usr/lib/aarch64-linux-gnu/libwayland-$l.so.0" \
        "$SR/usr/lib/aarch64-linux-gnu/libwayland-$l.so.0.24.0" "$P/lib/aarch64-linux-gnu/"
done
cp -a "$SR/usr/lib/aarch64-linux-gnu/libwayland-egl.so.1" \
      "$SR/usr/lib/aarch64-linux-gnu/libwayland-egl.so.1.24.0" "$P/lib/aarch64-linux-gnu/"

# Board scripts & extension probe fallback
cp -a "$S3"/scripts/run_stage3_translation.sh "$P/bin/"
if [ -r "$S3/x86/out/vkd3d_vk_ext_probe.sh" ] && [ -r "$S3/x86/out/vkd3d_required_exts.json" ]; then
  cp -a "$S3/x86/out/vkd3d_vk_ext_probe.sh" "$S3/x86/out/vkd3d_required_exts.json" "$P/bin/"
  chmod +x "$P/bin/vkd3d_vk_ext_probe.sh"
fi

cat > "$P/bin/mgs-stage3-env.sh" <<'EOT'
# source me:  . /opt/mgs-stage3/bin/mgs-stage3-env.sh
export MGS3=/opt/mgs-stage3
export PATH="$MGS3/bin:$PATH"
export LD_LIBRARY_PATH="$MGS3/lib/aarch64-linux-gnu:$MGS3/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export BOX64_LD_LIBRARY_PATH="$MGS3/lib/box64-x86_64-linux-gnu${BOX64_LD_LIBRARY_PATH:+:$BOX64_LD_LIBRARY_PATH}"
export VK_ADD_IMPLICIT_LAYER_PATH="$MGS3/share/vulkan/implicit_layer.d${VK_ADD_IMPLICIT_LAYER_PATH:+:$VK_ADD_IMPLICIT_LAYER_PATH}"
EOT

# Strip aarch64 ELFs and x86-64 GuestThunks to minimize eMMC footprint
find "$P" -type f \( -perm -u+x -o -name '*.so*' \) -print0 | while IFS= read -r -d '' f; do
  case "$(file -b "$f")" in
    *"ELF 64-bit"*"ARM aarch64"*) aarch64-linux-gnu-strip --strip-unneeded "$f" 2>/dev/null || true;;
    *"ELF 64-bit"*"x86-64"*)
      case "$f" in */GuestThunks/*) strip --strip-unneeded "$f" 2>/dev/null || true;; esac;;
  esac
done

cp "$S3"/VERSIONS.md "$S3"/README.md "$P/share/doc/mgs-stage3/" 2>/dev/null || true

T=$OUTD/stage3-gamescope-box64-fex-arm64.tar.zst
tar --owner=0 --group=0 --numeric-owner -C "$PKG" -cf - opt | zstd -19 -T4 -q -f -o "$T"

# Runtime Debian trixie arm64 package names (DT_NEEDED -> dpkg -S in sysroot; handles usrmerge /lib vs /usr/lib)
find "$P" -type f -print0 | xargs -0 -r file 2>/dev/null | grep 'ELF 64-bit.*ARM aarch64' | cut -d: -f1 \
 | while read -r f; do aarch64-linux-gnu-readelf -d "$f" 2>/dev/null | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p'; done | sort -u \
 | while read -r so; do
     find "$P" -name "$so" | grep -q . && continue
     p=$(find "$SR/usr/lib/aarch64-linux-gnu" "$SR/lib/aarch64-linux-gnu" -maxdepth 1 -name "$so" 2>/dev/null | head -1)
     [ -z "$p" ] && { echo "UNRESOLVED:$so" >&2; continue; }
     rel=${p#"$SR"}
     pk=""
     for cand in "$rel" "/usr${rel#/usr}" "${rel#/usr}"; do
       if pk=$(dpkg --admindir="$SR/var/lib/dpkg" -S "$cand" 2>/dev/null | cut -d: -f1 | head -1) && [ -n "$pk" ]; then
         break
       fi
     done
     [ -z "$pk" ] && echo "UNRESOLVED:$so" >&2 || echo "$pk"
   done | sed 's/:arm64$//' | sort -u > "$OUTD/stage3-gamescope-box64-fex-arm64.deps.auto"

# Hand-added runtime deps (dlopen'ed at run time or helper tools for board bench)
printf '%s\n' xwayland libvulkan1 mesa-vulkan-drivers vulkan-tools python3 libluajit-5.1-2 \
  libdecor-0-0 libdecor-0-plugin-1-cairo time zstd erofs-utils util-linux libseat1 seatd \
  libinput10 libxcb-errors0 hwdata weston libx11-6 libxcomposite1 libxres1 libxtst6 libxmu6 \
  | cat - "$OUTD/stage3-gamescope-box64-fex-arm64.deps.auto" | grep -v '^$' | sort -u > "$OUTD/stage3-gamescope-box64-fex-arm64.deps"
rm -f "$OUTD/stage3-gamescope-box64-fex-arm64.deps.auto"

( cd "$OUTD" && sha256sum stage3-gamescope-box64-fex-arm64.tar.zst stage3-gamescope-box64-fex-arm64.deps )
du -sh "$P"; ls -lh "$T"

# Publish unified Stage 3 artifacts into $SHARE (default $ROOT/http_share) and update SHA256SUMS under flock.
ROOT=${ROOT:-$(cd "$S3/../.." 2>/dev/null && pwd || echo /var/tmp/opi5p-mainline-gaming)}
SHARE=${SHARE:-$ROOT/http_share}
mkdir -p "$SHARE"
pub_files=(stage3-gamescope-box64-fex-arm64.tar.zst stage3-gamescope-box64-fex-arm64.deps)
if [ "$(realpath "$OUTD")" != "$(realpath "$SHARE")" ]; then
  cp -f "$OUTD/stage3-gamescope-box64-fex-arm64.tar.zst" "$OUTD/stage3-gamescope-box64-fex-arm64.deps" "$SHARE/"
fi
if [ -r "$S3/scripts/run_stage3_translation.sh" ]; then
  cp -f "$S3/scripts/run_stage3_translation.sh" "$SHARE/run_stage3_translation.sh"
  chmod 0755 "$SHARE/run_stage3_translation.sh"
  pub_files+=(run_stage3_translation.sh)
fi
for x86f in fex-rootfs-x86_64.erofs fex-rootfs-x86_64.zstd.erofs wine-dxvk-vkd3d-x86_64.tar.zst; do
  if [ -r "$S3/x86/out/$x86f" ]; then
    cp -f "$S3/x86/out/$x86f" "$SHARE/$x86f"
    pub_files+=("$x86f")
  fi
done
(
  cd "$SHARE"
  flock SHA256SUMS.lock bash -euo pipefail -c '
    touch SHA256SUMS
    tmp="SHA256SUMS.tmp.$$"
    cp SHA256SUMS "$tmp"
    for f in "$@"; do
      grep -Fv "  $f" "$tmp" > "$tmp.f" || true
      mv -f "$tmp.f" "$tmp"
      sha256sum "$f" >> "$tmp"
    done
    mv -f "$tmp" SHA256SUMS
  ' _ "${pub_files[@]}"
  echo "Published Stage 3 artifacts to $SHARE:"
  ls -lh "${pub_files[@]}"
)
