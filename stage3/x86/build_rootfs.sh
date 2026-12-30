#!/usr/bin/env bash
# Build the x86-64 guest rootfs (runtime erofs, dev sysroot tarball) for FEX-Emu / Box64.
# Run INSIDE a throwaway privileged container (needs chroot/mount), e.g.:
#   docker run --rm --privileged -v $PWD:/x86 -w /x86 mgs-host-x86:trixie ./build_rootfs.sh
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="${OUT:-$HERE/out}"
WORK="${WORK:-$HERE/work/rootfs-build}"   # persistent on the host bind mount so phases can be re-run
MIRROR="${MIRROR:-http://deb.debian.org/debian}"
SUITE=trixie
mkdir -p "$OUT" "$WORK" "$HERE/work/debcache"
PHASES="${PHASES:-rt dev pack}"

RUNTIME_PKGS="bash coreutils busybox util-linux findutils sed grep tar xz-utils ca-certificates \
libc6 libstdc++6 libgcc-s1 libvulkan1 libegl1 libgl1 libglx0 libdrm2 libgbm1 \
libwayland-client0 libwayland-cursor0 libwayland-egl1 \
libx11-6 libx11-xcb1 libxcb1 libxcb-xfixes0 libxcb-randr0 libxcb-xkb1 libxext6 libxrandr2 libxi6 libxcursor1 libxfixes3 \
libxinerama1 libxcomposite1 libxrender1 libxdamage1 libxxf86vm1 libxtst6 libxshmfence1 libxkbcommon0 libxkbcommon-x11-0 libxkbregistry0 \
libfreetype6 libfontconfig1 libpng16-16t64 libjpeg62-turbo libgnutls30t64 libpulse0 libasound2t64 \
libsdl2-2.0-0 libudev1 libusb-1.0-0 libcups2t64 libdbus-1-3 libunwind8 libxml2 libfaudio0 libopenal1"

DEV_PKGS="build-essential libvulkan-dev libx11-dev libxcb1-dev libdrm-dev libwayland-dev libasound2-dev \
libegl-dev libgl-dev libglx-dev libxrandr-dev libxext-dev libxfixes-dev libxrender-dev libsdl2-dev libxshmfence-dev \
libx11-xcb-dev libxcb-glx0-dev libxcb-dri2-0-dev libxcb-dri3-dev libxcb-present-dev libxcb-sync-dev libxcb-xfixes0-dev \
libxcb-randr0-dev libxcb-shm0-dev libgl1-mesa-dev libglvnd-dev"


has() { case " $PHASES " in *" $1 "*) return 0;; esac; return 1; }
chroot_apt() { chroot "$1" env DEBIAN_FRONTEND=noninteractive apt-get -o Dpkg::Use-Pty=0 -qq "${@:2}"; }

if has rt; then
  echo "== [rt] debootstrap runtime ($SUITE amd64)"
  rm -rf "$WORK/rt"
  debootstrap --arch=amd64 --variant=minbase --keyring=/usr/share/keyrings/debian-archive-keyring.gpg --cache-dir="$HERE/work/debcache" \
    --include="$(echo $RUNTIME_PKGS | tr ' ' ',')" "$SUITE" "$WORK/rt" "$MIRROR"
fi

if has dev; then
  echo "== [dev] sysroot for FEX thunk guest libs (X86_DEV_ROOTFS)"
  rm -rf "$WORK/dev"; cp -a "$WORK/rt" "$WORK/dev"
  mount -t proc proc "$WORK/dev/proc"; mount --bind /dev "$WORK/dev/dev"
  trap 'umount "$WORK/dev/dev" "$WORK/dev/proc" 2>/dev/null || true' EXIT
  chroot_apt "$WORK/dev" update
  chroot_apt "$WORK/dev" install -y --no-install-recommends $DEV_PKGS
  chroot_apt "$WORK/dev" clean
  umount "$WORK/dev/dev" "$WORK/dev/proc"; trap - EXIT
  rm -rf "$WORK"/dev/var/lib/apt/lists/* "$WORK"/dev/usr/share/{doc,man,info,locale} "$WORK"/dev/var/log/* "$WORK"/dev/var/cache/apt/*
  tar -C "$WORK/dev" --numeric-owner -cf - . | zstd -T3 -19 -f -o "$OUT/fex-devroot-x86_64.tar.zst"
  ls -l "$OUT/fex-devroot-x86_64.tar.zst"
fi

if has pack; then
  echo "== [pack] prune runtime copy"
  rm -rf "$WORK/pk"; cp -a "$WORK/rt" "$WORK/pk"; cd "$WORK/pk"
  # x86 Mesa software GL/EGL/gbm (pulled in by libgl1/libegl1 alternatives) is useless here: GL/Vulkan go to the
  # host through Box64 wrappers or FEX thunks. Dropping it removes LLVM + z3 (~250 MiB unpacked).
  PURGE="libglx-mesa0 libegl-mesa0 libgl1-mesa-dri mesa-libgallium libgbm1 libllvm19 libz3-4 libedit2 libdrm-amdgpu1 libdrm-radeon1 libdrm-intel1 libdrm-nouveau2 libsensors5 libelf1t64"
  for p in $PURGE; do case $p in *_KEEP) continue;; esac
    chroot . dpkg --purge --force-depends --force-remove-essential "$p" >/dev/null 2>&1 || true; done
  rm -rf var/cache/apt/* var/lib/apt/lists/* var/log/* usr/share/doc usr/share/man usr/share/info usr/share/lintian \
         usr/share/bash-completion usr/share/common-licenses/* usr/include usr/lib/gcc usr/share/zoneinfo/right usr/share/zoneinfo/posix
  find usr/share/locale -mindepth 1 -maxdepth 1 ! -name locale.alias -exec rm -rf {} + 2>/dev/null || true
  find usr/lib/x86_64-linux-gnu/gconv -type f ! -name 'gconv-modules*' \
     ! \( -name 'UTF-*' -o -name 'UNICODE*' -o -name 'ISO8859-1.so' -o -name 'ISO8859-15.so' -o -name 'CP125*' -o -name 'IBM437.so' -o -name 'IBM850.so' -o -name 'LIBGCC*' -o -name 'ANSI*' -o -name 'UCS*' -o -name 'EUC-JP.so' -o -name 'EUC-KR.so' -o -name 'GBK.so' -o -name 'BIG5.so' -o -name 'SJIS.so' -o -name 'CP93*' -o -name 'CP949.so' -o -name 'CP950.so' \) -delete 2>/dev/null || true
  find . -name '*.a' -delete; find . -name '*.la' -delete
  # FEX/Box64 conventions: reserved dirs for thunks/ICDs; mountpoints FEX overlays from the host.
  mkdir -p usr/lib/x86_64-linux-gnu/fex-emu/GuestThunks usr/share/vulkan/icd.d usr/share/vulkan/implicit_layer.d \
           etc/vulkan/icd.d proc sys dev tmp run mnt root home
  cat > usr/lib/x86_64-linux-gnu/fex-emu/GuestThunks/README <<'R'
Placeholder. FEX-Emu overlays libvulkan-guest.so (and friends) from the HOST dir <prefix>/share/fex-emu/GuestThunks
onto /usr/lib/x86_64-linux-gnu/libvulkan.so.1 at runtime (Data/ThunksDB.json), so nothing needs to be copied here.
R
  chmod 1777 tmp
  ldconfig -r . 2>/dev/null || chroot . /sbin/ldconfig
  echo "unpacked size: $(du -sm . | cut -f1) MiB"

  echo "== [pack] mkfs.erofs"
  rm -f "$OUT"/fex-rootfs-x86_64.erofs "$OUT"/fex-rootfs-x86_64.zstd.erofs
  EOPTS="-T0 -Efragments,ztailpacking,dedupe -C65536"
  mkfs.erofs -zlz4hc,9 $EOPTS "$OUT/fex-rootfs-x86_64.erofs" "$WORK/pk"
  zstd_img="$OUT/fex-rootfs-x86_64.zstd.erofs"
  if mkfs.erofs -zzstd,level=15 $EOPTS "$zstd_img.tmp" "$WORK/pk"; then
    mv -f "$zstd_img.tmp" "$zstd_img"
  else
    rm -f "$zstd_img.tmp"
    echo "zstd variant failed" >&2
  fi
  chroot "$WORK/pk" dpkg-query -W -f='${Package} ${Version}\n' | sort > "$OUT/fex-rootfs-x86_64.packages.txt"
  ( cd "$OUT" && sha256sum fex-rootfs-x86_64*.erofs fex-devroot-x86_64.tar.zst > SHA256SUMS.rootfs && ls -l fex-rootfs-x86_64*.erofs fex-devroot-x86_64.tar.zst )
fi
