#!/usr/bin/env bash
# Build mainline Linux for Orange Pi 5 Plus inside opi5p-mainline-builder:trixie.
# Inputs : $WORK/src/linux-$KVER.tar.xz, $REPRO/patches/linux/*.patch,
#          $REPRO/kernel/opi5p-mainline.config
# Outputs: $WORK/out/kernel/{Image,rk3588-orangepi-5-plus.dtb,config,System.map}
#          $WORK/out/modroot/lib/modules/<krel>
set -euo pipefail

WORK=${WORK:-/work}
REPRO=${REPRO:-$WORK/repro}
KVER=${KVER:-7.0.14}
JOBS=${JOBS:-$(nproc)}
export ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-
export KBUILD_BUILD_USER=opi5p KBUILD_BUILD_HOST=mainline-builder
export KBUILD_BUILD_TIMESTAMP=${KBUILD_BUILD_TIMESTAMP:-"2026-12-29 00:00:00 UTC"}

src=$WORK/build/linux-$KVER
out=$WORK/out
frag=$REPRO/kernel/opi5p-mainline.config

if [ "${KEEP_TREE:-0}" != 1 ] || [ ! -d "$src/.git" ]; then
  rm -rf "$src"
  mkdir -p "$WORK/build"
  tar -C "$WORK/build" -xf "$WORK/src/linux-$KVER.tar.xz"
  git -C "$src" init -q
  git -C "$src" -c user.name=opi5p -c user.email=opi5p@localhost add -A
  git -C "$src" -c user.name=opi5p -c user.email=opi5p@localhost commit -qm "Linux $KVER"
  for p in "$REPRO"/patches/linux/*.patch; do
    [ -e "$p" ] || continue
    echo "applying $(basename "$p")"
    git -C "$src" -c user.name=opi5p -c user.email=opi5p@localhost am -q --whitespace=nowarn "$p"
  done
fi

cd "$src"
make -s defconfig
scripts/kconfig/merge_config.sh -m -O . .config "$frag" >/dev/null
make -s olddefconfig

# Every symbol requested by the fragment must survive olddefconfig.
missing=0
while IFS= read -r line; do
  case "$line" in
    CONFIG_*=*)
      if ! grep -qxF "$line" .config; then
        echo "config mismatch: want '$line', got '$(grep -E "^(# )?${line%%=*}[= ]" .config || echo unset)'" >&2
        missing=1
      fi ;;
  esac
done < "$frag"
[ "$missing" = 0 ] || { echo "kernel config fragment not fully applied" >&2; exit 1; }

make -j"$JOBS" Image modules dtbs
krel=$(make -s kernelrelease)

rm -rf "$out/kernel" "$out/modroot"
mkdir -p "$out/kernel" "$out/modroot"
make -s INSTALL_MOD_PATH="$out/modroot" INSTALL_MOD_STRIP=1 modules_install
rm -f "$out/modroot/lib/modules/$krel/build" "$out/modroot/lib/modules/$krel/source"
cp arch/arm64/boot/Image "$out/kernel/Image"
cp arch/arm64/boot/dts/rockchip/rk3588-orangepi-5-plus.dtb "$out/kernel/"
cp .config "$out/kernel/config"
cp System.map "$out/kernel/System.map"
echo "$krel" > "$out/kernel/kernelrelease"
git log --oneline -n 10 > "$out/kernel/patches.txt"
echo "kernel $krel built"
