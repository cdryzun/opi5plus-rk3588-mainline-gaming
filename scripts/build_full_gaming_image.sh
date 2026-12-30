#!/usr/bin/env bash
# Assemble the sanitized, out-of-the-box full eMMC gaming image inside
# opi5p-mainline-builder:trixie (--privileged, with arm64 binfmt active).
#
# Inputs (mounted via HOST_WORK / SHARE_DIR):
#   $SHARE/opi5p-mainline-base.img.zst
#   $SHARE/mesa-main-arm64.{tar.zst,deps}
#   $SHARE/stage1-tools-arm64.{tar.zst,deps}
#   $SHARE/stage2-games-arm64.{tar.zst,deps}
#   $SHARE/stage2-data.tar.zst                  (SuperTuxKart 1.5 GPL/CC assets)
#   $SHARE/stage3-gamescope-box64-fex-arm64.{tar.zst,deps}
#   $SHARE/wine-dxvk-vkd3d-x86_64.tar.zst
#   $SHARE/fex-rootfs-x86_64.erofs
#   $SHARE/run_stage1_gpu_bench.sh
#   $SHARE/run_stage3_translation.sh
#
# Outputs ($OUT_DIR):
#   opi5p-rk3588-mainline-7.0.14-gaming-full.img
#   opi5p-rk3588-mainline-7.0.14-gaming-full.img.zst
#   opi5p-rk3588-mainline-7.0.14-gaming-full.sha256
#   opi5p-rk3588-mainline-7.0.14-gaming-full.manifest
set -euo pipefail

REPRO=${REPRO:-/work/repro}
SHARE=${SHARE:-/work/http_share}
WORK_TMP=${WORK_TMP:-/work/full_build_tmp}
OUT_DIR=${OUT_DIR:-/work/full_out}
NAME=${NAME:-opi5p-rk3588-mainline-7.0.14-gaming-full}
IMG_MIB=${IMG_MIB:-4096}
DEFAULT_USER=${DEFAULT_USER:-orangepi}
DEFAULT_PASS=${DEFAULT_PASS:-orangepi}
ROOT_PARTUUID=${ROOT_PARTUUID:-6f7b5e2a-5c1d-4b8e-9a3f-0e1d2c3b4a51}
ROOT_FSUUID=${ROOT_FSUUID:-2c0f8a6e-91d4-4e7b-8f35-7a1b9c4d2e60}
START_SECTOR=32768
UBOOT_BYTES=${UBOOT_BYTES:-9638400}
MAX_ZST_BYTES=${MAX_ZST_BYTES:-2000000000}

[[ "$DEFAULT_USER" =~ ^[a-z_][a-z0-9_-]*$ ]] || { echo "invalid DEFAULT_USER: $DEFAULT_USER" >&2; exit 1; }

MNT="$WORK_TMP/base_mnt"
STAGE="$WORK_TMP/stage"
BASE_IMG="$WORK_TMP/base.img"
UBOOT_BIN="$WORK_TMP/u-boot-rockchip.bin"

cleanup() {
  umount "$STAGE/proc" 2>/dev/null || true
  umount "$STAGE/sys" 2>/dev/null || true
  umount "$STAGE/dev/pts" 2>/dev/null || true
  umount "$STAGE/dev" 2>/dev/null || true
  umount "$MNT" 2>/dev/null || true
}
trap cleanup EXIT

rm -rf "$WORK_TMP"
mkdir -p "$MNT" "$STAGE" "$OUT_DIR"

echo "== 1. Unpack Stage 0 base image and extract LBA 64 U-Boot"
zstd -dq -T0 -c "$SHARE/opi5p-mainline-base.img.zst" > "$BASE_IMG"
dd if="$BASE_IMG" of="$UBOOT_BIN" bs=1 skip=32768 count="$UBOOT_BYTES" status=none
echo "Extracted U-Boot: $(sha256sum "$UBOOT_BIN")"

mount -o ro,loop,offset=$((START_SECTOR * 512)) "$BASE_IMG" "$MNT"
cp -a "$MNT/." "$STAGE/"
umount "$MNT"
rm -f "$BASE_IMG"

echo "== 2. Scrub any inherited SSH keys, host keys, and machine-id before customization"
rm -rf "$STAGE/root/.ssh" "$STAGE/home/$DEFAULT_USER/.ssh"
rm -f "$STAGE"/etc/ssh/ssh_host_* "$STAGE/var/lib/dbus/machine-id"
: > "$STAGE/etc/machine-id"

echo "== 3. Install runtime Debian trixie ARM64 dependencies and MangoHud"
mapfile -t DEPS < <(
  cat \
    "$SHARE/mesa-main-arm64.deps" \
    "$SHARE/stage1-tools-arm64.deps" \
    "$SHARE/stage2-games-arm64.deps" \
    "$SHARE/stage3-gamescope-box64-fex-arm64.deps" \
    | sed 's/#.*//' | tr -s '[:space:]' '\n' | sed '/^$/d' | sort -u
)
DEPS+=(mangohud)
echo "Installing ${#DEPS[@]} packages inside arm64 chroot..."

mount --bind /dev "$STAGE/dev"
mount --bind /dev/pts "$STAGE/dev/pts"
mount -t proc proc "$STAGE/proc"
mount -t sysfs sysfs "$STAGE/sys"

RESOLV_LINK=""
if [ -L "$STAGE/etc/resolv.conf" ]; then
  RESOLV_LINK=$(readlink "$STAGE/etc/resolv.conf")
  rm -f "$STAGE/etc/resolv.conf"
elif [ -e "$STAGE/etc/resolv.conf" ]; then
  mv "$STAGE/etc/resolv.conf" "$STAGE/etc/resolv.conf.opi5p"
fi
cp /etc/resolv.conf "$STAGE/etc/resolv.conf"

chroot "$STAGE" env DEBIAN_FRONTEND=noninteractive apt-get update -qq
chroot "$STAGE" env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${DEPS[@]}"
chroot "$STAGE" env DEBIAN_FRONTEND=noninteractive apt-get clean
rm -rf "$STAGE"/var/lib/apt/lists/* "$STAGE"/var/cache/apt/archives/*.deb "$STAGE"/var/cache/apt/archives/partial/*

rm -f "$STAGE/etc/resolv.conf"
if [ -n "$RESOLV_LINK" ]; then
  ln -s "$RESOLV_LINK" "$STAGE/etc/resolv.conf"
elif [ -e "$STAGE/etc/resolv.conf.opi5p" ]; then
  mv "$STAGE/etc/resolv.conf.opi5p" "$STAGE/etc/resolv.conf"
fi

umount "$STAGE/proc" "$STAGE/sys" "$STAGE/dev/pts" "$STAGE/dev"

echo "== 4. Unpack Mesa 26.3.3 and Stage 1 / 2 / 3 payloads (excluding non-redistributable game data)"
tar -I zstd -xf "$SHARE/mesa-main-arm64.tar.zst" -C "$STAGE"
tar -I zstd -xf "$SHARE/stage1-tools-arm64.tar.zst" -C "$STAGE"
tar -I zstd -xf "$SHARE/stage2-games-arm64.tar.zst" -C "$STAGE"
tar -I zstd -xf "$SHARE/stage2-data.tar.zst" -C "$STAGE"
tar -I zstd -xf "$SHARE/stage3-gamescope-box64-fex-arm64.tar.zst" -C "$STAGE"
mkdir -p "$STAGE/opt" "$STAGE/var/lib/mgs" "$STAGE/mnt/x86root"
tar -I zstd -xf "$SHARE/wine-dxvk-vkd3d-x86_64.tar.zst" -C "$STAGE/opt"
install -m 644 "$SHARE/fex-rootfs-x86_64.erofs" "$STAGE/var/lib/mgs/fex-rootfs-x86_64.erofs"
install -m 755 "$SHARE/run_stage1_gpu_bench.sh" "$STAGE/opt/mgs-stage1/bin/run_stage1_gpu_bench.sh"
install -m 755 "$SHARE/run_stage3_translation.sh" "$STAGE/opt/mgs-stage3/bin/run_stage3_translation.sh"

# Strictly exclude unclear-license pspautotests and extracted Quake Shareware pak0.pak.
rm -rf "$STAGE/opt/mgs-stage2/data/pspautotests" \
       "$STAGE/opt/mgs-stage2/data/quake" \
       "$STAGE/opt/mgs-stage2/doc/pspautotests.rev"

# Replace pre-release /opt docs with sanitized repository docs so zero build-host IPs/paths remain.
[ -r "$REPRO/stage1/README.md" ] && install -m 644 "$REPRO/stage1/README.md" "$STAGE/opt/mgs-stage1/README.md"
[ -f "$STAGE/opt/mgs-stage1/VERSIONS.txt" ] && sed -E -i 's/ on [^,]+, prefix / on x86_64-build-host, prefix /' "$STAGE/opt/mgs-stage1/VERSIONS.txt"
[ -r "$REPRO/stage2/README.md" ] && install -m 644 "$REPRO/stage2/README.md" "$STAGE/opt/mgs-stage2/doc/README.md"
[ -r "$REPRO/stage2/VERSIONS.md" ] && install -m 644 "$REPRO/stage2/VERSIONS.md" "$STAGE/opt/mgs-stage2/doc/VERSIONS.md"
[ -r "$REPRO/stage3/README.md" ] && install -m 644 "$REPRO/stage3/README.md" "$STAGE/opt/mgs-stage3/share/doc/mgs-stage3/README.md"
[ -r "$REPRO/stage3/VERSIONS.md" ] && install -m 644 "$REPRO/stage3/VERSIONS.md" "$STAGE/opt/mgs-stage3/share/doc/mgs-stage3/VERSIONS.md"

cat > "$STAGE/opt/mgs-stage2/README-DATA.txt" <<'TXT'
Pre-bundled game data:
- SuperTuxKart 1.5 (/opt/mgs-stage2/data/stk): GPL-3.0+ engine and CC-BY-SA/CC0/GPL assets.

Omitted from binary redistribution for clean licensing:
- Quake 1 Shareware pak0.pak: download the unmodified official quake106.zip separately if you wish to run /opt/mgs-stage2/bin/vkquake.
- pspautotests: omitted because upstream LICENSE.txt carries placeholder wording; build from upstream if you wish to test /opt/mgs-stage2/bin/PPSSPPHeadless.
TXT

# Required by cross-compiled Gamescope 3.17.4 Xwayland lookup path.
ln -sfn / "$STAGE/sysroot"

# Copy repository third-party notices into /usr/share/doc.
install -d -m 755 "$STAGE/usr/share/doc/opi5p-mainline-gaming"
if [ -r "$REPRO/THIRD_PARTY_NOTICES.md" ]; then
  install -m 644 "$REPRO/THIRD_PARTY_NOTICES.md" "$STAGE/usr/share/doc/opi5p-mainline-gaming/THIRD_PARTY_NOTICES.md"
fi
if [ -r "$REPRO/LICENSE" ]; then
  install -m 644 "$REPRO/LICENSE" "$STAGE/usr/share/doc/opi5p-mainline-gaming/LICENSE"
fi

echo "== 5. Apply out-of-the-box overlay, fstab EROFS mount, default login, and systemd services"
cp -a "$REPRO/rootfs/full_overlay/." "$STAGE/"
sed -i "s/^User=.*/User=$DEFAULT_USER/; s/^Group=.*/Group=$DEFAULT_USER/; s|^Environment=HOME=.*|Environment=HOME=/home/$DEFAULT_USER|" \
  "$STAGE/etc/systemd/system/opi5p-game-demo.service"
chown -R 0:0 "$STAGE/etc/systemd" "$STAGE/etc/profile.d" "$STAGE/etc/skel" "$STAGE/usr/local/bin" "$STAGE/etc/motd" "$STAGE/usr/share/doc/linux-firmware"
chmod 755 "$STAGE/usr/local/bin/opi5p-osd-sampler.py" "$STAGE/usr/local/bin/opi5p-game-demo-loop.sh"
chmod 644 "$STAGE/etc/profile.d/zz-mesa-main.sh" "$STAGE/etc/motd" "$STAGE/usr/share/doc/linux-firmware/"*
test -s "$STAGE/usr/share/doc/linux-firmware/LICENCE.mali-csffw-vpu"
test -s "$STAGE/usr/share/doc/linux-firmware/LICENCE.rtlwifi-firmware.txt"
test -r "$STAGE/usr/share/doc/firmware-realtek/copyright"

uid=$(chroot "$STAGE" id -u "$DEFAULT_USER")
gid=$(chroot "$STAGE" id -g "$DEFAULT_USER")
install -d -m 755 -o "$uid" -g "$gid" "$STAGE/home/$DEFAULT_USER/.config" "$STAGE/home/$DEFAULT_USER/.config/MangoHud"
install -m 644 -o "$uid" -g "$gid" \
  "$STAGE/etc/skel/.config/MangoHud/MangoHud.conf" \
  "$STAGE/home/$DEFAULT_USER/.config/MangoHud/MangoHud.conf"

if ! grep -q '/var/lib/mgs/fex-rootfs-x86_64.erofs' "$STAGE/etc/fstab"; then
  printf '/var/lib/mgs/fex-rootfs-x86_64.erofs\t/mnt/x86root\terofs\tro,loop,nofail\t0\t0\n' >> "$STAGE/etc/fstab"
fi

# Configure default user password (non-expired so weston-panel.service PAMName=login boots cleanly);
# keep root password locked and disallow root password SSH login.
printf '%s:%s\n' "$DEFAULT_USER" "$DEFAULT_PASS" | chroot "$STAGE" chpasswd
chroot "$STAGE" passwd -l root
printf 'PermitRootLogin prohibit-password\nPubkeyAuthentication yes\nPasswordAuthentication yes\nKbdInteractiveAuthentication yes\n' \
  > "$STAGE/etc/ssh/sshd_config.d/10-opi5p.conf"

chroot "$STAGE" /bin/bash -euxo pipefail <<'EOF'
systemctl enable opi5p-osd-sampler.service opi5p-game-demo.service
# Verify sshd configuration syntax with an ephemeral host key, then remove it immediately.
mkdir -p /run/sshd
ssh-keygen -q -t ed25519 -N "" -f /tmp/.sshd_test_key
/usr/sbin/sshd -t -h /tmp/.sshd_test_key
rm -f /tmp/.sshd_test_key /tmp/.sshd_test_key.pub
EOF

echo "== 6. ARM64 chroot shared-library (ldd) verification across Mesa and Stage 1/2/3"
chroot "$STAGE" /bin/bash -euo pipefail <<'EOF'
check_ldd() {
  local extra_ld=$1; shift
  for bin in "$@"; do
    local out
    out=$(LD_LIBRARY_PATH="$extra_ld" ldd "$bin")
    if printf '%s\n' "$out" | grep -q 'not found'; then
      echo "MISSING LIB in $bin:" >&2
      printf '%s\n' "$out" | grep 'not found' >&2
      exit 1
    fi
  done
}
check_ldd "/opt/mesa-main/lib" \
  /opt/mesa-main/lib/libvulkan_panfrost.so \
  /opt/mesa-main/lib/libgallium-*.so \
  /opt/mesa-main/lib/dri/panthor_dri.so
check_ldd "/opt/mesa-main/lib" \
  /opt/mgs-stage1/bin/vkmark \
  /opt/mgs-stage1/bin/glmark2-es2-wayland \
  /opt/mgs-stage1/bin/vk_submit_latency
check_ldd "/opt/mgs-stage2/lib:/opt/mesa-main/lib" \
  /opt/mgs-stage2/bin/supertuxkart \
  /opt/mgs-stage2/bin/vkquake \
  /opt/mgs-stage2/bin/PPSSPPHeadless
check_ldd "/opt/mgs-stage3/lib/aarch64-linux-gnu:/opt/mesa-main/lib" \
  /opt/mgs-stage3/bin/gamescope \
  /opt/mgs-stage3/bin/box64 \
  /opt/mgs-stage3/bin/FEX
echo "ldd verification PASSED (0 missing shared libraries)"
EOF

echo "== 7. Final hygiene scrub"
rm -rf "$STAGE/root/.ssh" "$STAGE/home/$DEFAULT_USER/.ssh" \
       "$STAGE"/etc/ssh/ssh_host_* "$STAGE/var/lib/dbus/machine-id" \
       "$STAGE/root/.bash_history" "$STAGE/home/$DEFAULT_USER/.bash_history" \
       "$STAGE"/var/log/journal/* "$STAGE"/tmp/* "$STAGE"/var/tmp/*
: > "$STAGE/etc/machine-id"
if grep -qE '[[:space:]]swap[[:space:]]' "$STAGE/etc/fstab"; then
  echo "unexpected swap entry in fstab" >&2
  exit 1
fi

cat >> "$STAGE/etc/opi5p-image-release" <<EOF
VARIANT=gaming-full-ootb
MESA=26.3.3
FULL_BUILD_DATE=$(date -u +%FT%TZ)
EOF

echo "== 8. Pack GPT disk image ($IMG_MIB MiB sparse) + LBA 64 U-Boot + zstd"
img="$OUT_DIR/$NAME.img"
rm -f "$img" "$img.zst"
truncate -s "${IMG_MIB}M" "$img"
sgdisk -o -n "1:$START_SECTOR:0" -t 1:8305 -c 1:rootfs -u "1:$ROOT_PARTUUID" -A 1:set:2 "$img"
end=$(sgdisk -i 1 "$img" | awk '/Last sector/ {print $3}')
sectors=$((end - START_SECTOR + 1))
used_kib=$(du -sk --apparent-size "$STAGE" | cut -f1)
echo "Full rootfs apparent size: $((used_kib / 1024)) MiB, partition: $((sectors / 2048)) MiB"

part="$WORK_TMP/rootfs-part.ext4"
rm -f "$part"
truncate -s $((sectors * 512)) "$part"
mkfs.ext4 -q -F -L rootfs -U "$ROOT_FSUUID" -m 1 \
  -O ^orphan_file,^metadata_csum_seed -E lazy_itable_init=0,lazy_journal_init=0 \
  -d "$STAGE" "$part"
e2fsck -fn "$part"
dd if="$part" of="$img" bs=4M seek=$((START_SECTOR * 512)) oflag=seek_bytes conv=notrunc,sparse status=none
rm -f "$part"

max_uboot_bytes=$(((START_SECTOR - 64) * 512))
[ "$(stat -c %s "$UBOOT_BIN")" -le "$max_uboot_bytes" ] || { echo "U-Boot overlaps partition 1" >&2; exit 1; }
dd if="$UBOOT_BIN" of="$img" bs=512 seek=64 conv=notrunc status=none
sgdisk -v "$img"

zstd -q -T0 -15 "$img" -o "$img.zst"
raw_bytes=$(stat -c %s "$img")
zst_bytes=$(stat -c %s "$img.zst")
echo "Raw size: $raw_bytes bytes, Compressed size: $zst_bytes bytes"
[ "$zst_bytes" -lt "$MAX_ZST_BYTES" ] || { echo "ERROR: $img.zst ($zst_bytes B) exceeds limit $MAX_ZST_BYTES B" >&2; exit 1; }

( cd "$OUT_DIR" && sha256sum "$NAME.img" "$NAME.img.zst" > "$NAME.sha256" )
cat > "$OUT_DIR/$NAME.manifest" <<EOF
image=$NAME.img.zst
raw_size_bytes=$raw_bytes
zst_size_bytes=$zst_bytes
rootfs_apparent_mib=$((used_kib / 1024))
root_partuuid=$ROOT_PARTUUID
uboot_offset_sector=64
uboot_size_bytes=$UBOOT_BYTES
rootfs_start_sector=$START_SECTOR
EOF
cat "$OUT_DIR/$NAME.sha256" "$OUT_DIR/$NAME.manifest"
