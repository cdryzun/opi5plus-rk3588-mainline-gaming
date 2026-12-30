#!/usr/bin/env bash
# Fetch pinned upstream sources into $WORK/src. Idempotent.
set -euo pipefail

WORK=${WORK:-/var/tmp/opi5p-mainline-gaming/kernel}
KVER=${KVER:-7.0.14}
UBOOT_TAG=${UBOOT_TAG:-v2026.10}
RKBIN_REF=${RKBIN_REF:-3e288fe814e059dd06833495f845cab04ac20a5c}
FW_TAG=${FW_TAG:-20261215}

src=$WORK/src
mkdir -p "$src"
cd "$src"

if [ ! -f "linux-$KVER.tar.xz" ]; then
  curl -fL --retry 3 -o "linux-$KVER.tar.xz.part" \
    "https://cdn.kernel.org/pub/linux/kernel/v${KVER%%.*}.x/linux-$KVER.tar.xz"
  mv "linux-$KVER.tar.xz.part" "linux-$KVER.tar.xz"
fi
curl -fsSL "https://cdn.kernel.org/pub/linux/kernel/v${KVER%%.*}.x/sha256sums.asc" \
  | grep " linux-$KVER.tar.xz\$" | sha256sum -c -

if [ ! -d u-boot/.git ]; then
  rm -rf u-boot
  git clone --depth 1 --branch "$UBOOT_TAG" https://github.com/u-boot/u-boot.git u-boot
fi
if [ "$(git -C u-boot describe --tags --exact-match 2>/dev/null || true)" != "$UBOOT_TAG" ]; then
  git -C u-boot fetch --depth 1 origin "refs/tags/$UBOOT_TAG:refs/tags/$UBOOT_TAG"
  git -C u-boot checkout --detach "refs/tags/$UBOOT_TAG"
fi

if [ ! -d rkbin/.git ]; then
  rm -rf rkbin
  git init -q rkbin
  git -C rkbin remote add origin https://github.com/rockchip-linux/rkbin.git
fi
if [ "$(git -C rkbin rev-parse HEAD 2>/dev/null || true)" != "$RKBIN_REF" ]; then
  git -C rkbin fetch -q --depth 1 origin "$RKBIN_REF"
  git -C rkbin checkout -q --detach "$RKBIN_REF"
fi

if [ ! -d linux-firmware/.git ]; then
  rm -rf linux-firmware
  git clone --depth 1 --branch "$FW_TAG" --filter=blob:none --sparse \
    https://git.kernel.org/pub/scm/linux/kernel/git/firmware/linux-firmware.git linux-firmware
  git -C linux-firmware sparse-checkout set arm/mali rtw89 rtl_bt rtl_nic rtlwifi
fi
if [ "$(git -C linux-firmware describe --tags --exact-match 2>/dev/null || true)" != "$FW_TAG" ] && \
   [ "$(git -C linux-firmware rev-parse HEAD 2>/dev/null || true)" != "$FW_TAG" ]; then
  git -C linux-firmware fetch --depth 1 origin "refs/tags/$FW_TAG:refs/tags/$FW_TAG" || git -C linux-firmware fetch --depth 1 origin "$FW_TAG"
  git -C linux-firmware checkout --detach FETCH_HEAD
  git -C linux-firmware sparse-checkout set arm/mali rtw89 rtl_bt rtl_nic rtlwifi
fi

echo "sources ready in $src"
