#!/usr/bin/env bash
# Assemble the bootable eMMC image (privileged container).
# Layout: GPT, LBA 64 u-boot-rockchip.bin (idbloader + u-boot.itb),
#         p1 ext4 rootfs from 16 MiB to the end (legacy BIOS bootable, extlinux).
set -euo pipefail

WORK=${WORK:-/work}
REPRO=${REPRO:-$WORK/repro}
BASE=${BASE:-/rootfs/base}
STAGE=${STAGE:-/rootfs/stage}
ART=${ART:-/artifacts}
NAME=${NAME:-opi5p-mainline-base}
IMG_MIB=${IMG_MIB:-3584}
DEFAULT_USER=${DEFAULT_USER:-orangepi}
ROOT_PARTUUID=${ROOT_PARTUUID:-6f7b5e2a-5c1d-4b8e-9a3f-0e1d2c3b4a51}
ROOT_FSUUID=${ROOT_FSUUID:-2c0f8a6e-91d4-4e7b-8f35-7a1b9c4d2e60}
START_SECTOR=32768

out=$WORK/out
fw=$WORK/src/linux-firmware
krel=$(cat "$out/kernel/kernelrelease")
[ "$IMG_MIB" -le 4096 ] || { echo "image must be <= 4 GiB" >&2; exit 1; }
[ -e "$BASE/.complete" ] || { echo "base rootfs missing, run build_rootfs.sh" >&2; exit 1; }
[[ "$DEFAULT_USER" =~ ^[a-z_][a-z0-9_-]*$ ]] || { echo "invalid DEFAULT_USER: $DEFAULT_USER" >&2; exit 1; }

echo "== staging rootfs for kernel $krel"
rm -rf "$STAGE"
mkdir -p "$STAGE"
cp -a "$BASE/." "$STAGE/"
rm -f "$STAGE/.complete" "$STAGE"/.stage-*
cp -a "$REPRO/rootfs/overlay/." "$STAGE/"
sed -i "s/^User=.*/User=$DEFAULT_USER/" "$STAGE/etc/systemd/system/weston-panel.service"
chown -R 0:0 "$STAGE/etc/systemd" "$STAGE/etc/xdg" "$STAGE/usr/local/sbin"
chmod 755 "$STAGE/usr/local/sbin/opi5p-growroot"

# SSH: require valid OpenSSH public keys (never private keys) unless ALLOW_NO_SSH_LOGIN=1.
AUTHORIZED_KEYS_FILE=${AUTHORIZED_KEYS_FILE:-$REPRO/rootfs/authorized_keys}
uid=$(chroot "$STAGE" id -u "$DEFAULT_USER")
gid=$(chroot "$STAGE" id -g "$DEFAULT_USER")
install -d -m 700 "$STAGE/root/.ssh"
install -d -m 700 -o "$uid" -g "$gid" "$STAGE/home/$DEFAULT_USER/.ssh"
prepare_authorized_keys() {
  local src=$1 dst=$2
  [ -r "$src" ] || return 1
  if grep -q 'PRIVATE KEY-----' "$src"; then
    echo "error: $src appears to contain a PRIVATE KEY; refusing to embed into image" >&2
    return 1
  fi
  : > "$dst"
  local count=0 line rc
  while IFS= read -r line || [ -n "$line" ]; do
    line=${line%$'\r'}
    if [[ "$line" =~ ^[[:space:]]*(#|$) ]]; then continue; fi
    if ! printf '%s\n' "$line" | grep -Eq '(^|[[:space:]])(ssh-(rsa|ed25519|dss)|ecdsa-sha2-nistp(256|384|521)|sk-(ssh-ed25519|ecdsa-sha2-nistp256)@openssh\.com)[[:space:]]+[A-Za-z0-9+/=]+'; then
      echo "error: invalid authorized_keys line in $src" >&2
      return 1
    fi
    rc=0
    if command -v ssh-keygen >/dev/null 2>&1; then
      local tmpf
      tmpf=$(mktemp)
      printf '%s\n' "$line" > "$tmpf"
      ssh-keygen -l -f "$tmpf" >/dev/null 2>&1 || rc=$?
      rm -f "$tmpf"
    elif [ -x "$STAGE/usr/bin/ssh-keygen" ]; then
      local tmp_in_stage="/tmp/.opi5p-authkey-line.$$"
      printf '%s\n' "$line" > "$STAGE$tmp_in_stage"
      chroot "$STAGE" ssh-keygen -l -f "$tmp_in_stage" >/dev/null 2>&1 || rc=$?
      rm -f "$STAGE$tmp_in_stage"
    else
      echo "error: ssh-keygen not available in builder container or rootfs; install openssh-client" >&2
      return 1
    fi
    [ "$rc" -eq 0 ] || { echo "error: ssh-keygen rejected public key line in $src" >&2; return 1; }
    printf '%s\n' "$line" >> "$dst"
    count=$((count + 1))
  done < "$src"
  [ "$count" -gt 0 ]
}
clean_auth_keys=$(mktemp)
if prepare_authorized_keys "$AUTHORIZED_KEYS_FILE" "$clean_auth_keys"; then
  install -m 600 "$clean_auth_keys" "$STAGE/root/.ssh/authorized_keys"
  install -m 600 -o "$uid" -g "$gid" "$clean_auth_keys" "$STAGE/home/$DEFAULT_USER/.ssh/authorized_keys"
  rm -f "$clean_auth_keys"
elif [ "${ALLOW_NO_SSH_LOGIN:-0}" = 1 ]; then
  rm -f "$clean_auth_keys"
  echo "warn: ALLOW_NO_SSH_LOGIN=1 set; building image without SSH authorized_keys" >&2
else
  rm -f "$clean_auth_keys"
  echo "error: no valid SSH public key found in $AUTHORIZED_KEYS_FILE (comments/blank lines/private keys rejected); provide a real public key or set ALLOW_NO_SSH_LOGIN=1 explicitly" >&2
  exit 1
fi
rm -f "$STAGE"/etc/ssh/ssh_host_*
printf 'PermitRootLogin prohibit-password\nPubkeyAuthentication yes\nPasswordAuthentication no\n' > "$STAGE/etc/ssh/sshd_config.d/10-opi5p.conf"

: > "$STAGE/etc/machine-id"
rm -f "$STAGE/var/lib/dbus/machine-id"
cat > "$STAGE/etc/hosts" <<EOF
127.0.0.1	localhost
127.0.1.1	opi5p-mainline
::1		localhost ip6-localhost ip6-loopback
EOF
cat > "$STAGE/etc/fstab" <<EOF
PARTUUID=$ROOT_PARTUUID	/	ext4	defaults,noatime,commit=30	0	1
tmpfs	/tmp	tmpfs	defaults,nosuid,nodev,size=512M	0	0
EOF
cat > "$STAGE/etc/apt/sources.list.d/debian.sources" <<EOF
Types: deb
URIs: http://deb.debian.org/debian
Suites: trixie trixie-updates
Components: main contrib non-free non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg

Types: deb
URIs: http://deb.debian.org/debian-security
Suites: trixie-security
Components: main contrib non-free non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
EOF
rm -f "$STAGE/etc/apt/sources.list"

echo "== kernel, modules, dtb"
install -d "$STAGE/boot/dtbs/rockchip" "$STAGE/boot/extlinux"
install -m 644 "$out/kernel/Image" "$STAGE/boot/Image"
install -m 644 "$out/kernel/rk3588-orangepi-5-plus.dtb" "$STAGE/boot/dtbs/rockchip/"
install -m 644 "$out/kernel/config" "$STAGE/boot/config-$krel"
install -m 644 "$out/kernel/System.map" "$STAGE/boot/System.map-$krel"
rm -rf "$STAGE/usr/lib/modules"
mkdir -p "$STAGE/usr/lib/modules"
cp -a "$out/modroot/lib/modules/$krel" "$STAGE/usr/lib/modules/"
chroot "$STAGE" depmod -a "$krel"

echo "== firmware"
fwdir=$STAGE/usr/lib/firmware
install -D -m 644 "$fw/arm/mali/arch10.8/mali_csffw.bin" "$fwdir/arm/mali/arch10.8/mali_csffw.bin"
for f in rtw89/rtw8852b_fw-2.bin rtw89/rtw8852b_fw-1.bin rtw89/rtw8852b_fw.bin \
         rtw89/rtw8852bt_fw-1.bin rtl_bt/rtl8852bu_fw.bin rtl_bt/rtl8852bu_config.bin \
         rtl_nic/rtl8125b-2.fw; do
  if [ -e "$fw/$f" ]; then
    install -D -m 644 "$fw/$f" "$fwdir/$f"
  fi
done
for f in arm/mali/arch10.8/mali_csffw.bin rtw89/rtw8852b_fw-2.bin rtw89/rtw8852b_fw-1.bin \
         rtl_bt/rtl8852bu_fw.bin rtl_bt/rtl8852bu_config.bin rtl_nic/rtl8125b-2.fw; do
  if [ -e "$fwdir/$f" ] || [ -e "$fwdir/$f.zst" ] || [ -e "$fwdir/$f.xz" ]; then
    echo "firmware ok: $f"
  else
    echo "firmware MISSING: $f" >&2
    exit 1
  fi
done

echo "== bootloader config"
cat > "$STAGE/boot/extlinux/extlinux.conf" <<EOF
default mainline
menu title Orange Pi 5 Plus mainline
prompt 0
timeout 20

label mainline
	menu label Linux $krel
	kernel /boot/Image
	fdt /boot/dtbs/rockchip/rk3588-orangepi-5-plus.dtb
	append root=PARTUUID=$ROOT_PARTUUID rootfstype=ext4 rootwait rw console=tty1 console=ttyS2,1500000n8 earlycon=uart8250,mmio32,0xfeb50000 loglevel=7 systemd.show_status=1 panic=10
EOF

echo "== systemd units"
chroot "$STAGE" /usr/bin/env DEFAULT_USER="$DEFAULT_USER" /bin/bash -euxo pipefail <<'EOF'
systemctl enable systemd-networkd systemd-resolved systemd-timesyncd ssh \
  opi5p-growroot.service opi5p-ssh-hostkeys.service weston-panel.service
systemctl set-default graphical.target
systemctl mask systemd-firstboot.service
ln -sf /run/systemd/resolve/stub-resolv.conf /etc/resolv.conf
mkdir -p /var/lib/systemd/linger
rm -f /var/lib/systemd/linger/orangepi
touch "/var/lib/systemd/linger/$DEFAULT_USER"
for bin in sgdisk growpart partx resize2fs weston cage kmsprint modetest evtest i2cdetect; do
  command -v "$bin" >/dev/null || { echo "missing tool in rootfs: $bin" >&2; exit 1; }
done
EOF
# No disk swap: zram-generator provides /dev/zram0 only.
if grep -q swap "$STAGE/etc/fstab"; then
  echo "unexpected swap in fstab" >&2
  exit 1
fi

cat > "$STAGE/etc/opi5p-image-release" <<EOF
NAME=$NAME
KERNEL=$krel
UBOOT=$(head -n 1 "$out/uboot/versions.txt")
BUILD_DATE=$(date -u +%FT%TZ)
EOF

echo "== disk image"
mkdir -p "$ART"
img=$ART/$NAME.img
rm -f "$img" "$img.zst"
truncate -s "${IMG_MIB}M" "$img"
sgdisk -o -n "1:$START_SECTOR:0" -t 1:8305 -c 1:rootfs -u "1:$ROOT_PARTUUID" -A 1:set:2 "$img"
end=$(sgdisk -i 1 "$img" | awk '/Last sector/ {print $3}')
sectors=$((end - START_SECTOR + 1))
used_kib=$(du -sk --apparent-size "$STAGE" | cut -f1)
echo "rootfs apparent size ${used_kib} KiB, partition $((sectors / 2048)) MiB"

part=/artifacts/.rootfs-part.ext4
rm -f "$part"
truncate -s $((sectors * 512)) "$part"
mkfs.ext4 -q -F -L rootfs -U "$ROOT_FSUUID" -m 1 \
  -O ^orphan_file,^metadata_csum_seed -E lazy_itable_init=0,lazy_journal_init=0 \
  -d "$STAGE" "$part"
e2fsck -fn "$part"
dd if="$part" of="$img" bs=4M seek=$((START_SECTOR * 512)) oflag=seek_bytes conv=notrunc,sparse status=none
rm -f "$part"
uboot_size=$(stat -c %s "$out/uboot/u-boot-rockchip.bin")
max_uboot_bytes=$(((START_SECTOR - 64) * 512))
[ "$uboot_size" -le "$max_uboot_bytes" ] || {
  echo "error: u-boot-rockchip.bin ($uboot_size bytes) overlaps rootfs partition starting at sector $START_SECTOR (max $max_uboot_bytes bytes)" >&2
  exit 1
}
dd if="$out/uboot/u-boot-rockchip.bin" of="$img" bs=512 seek=64 conv=notrunc status=none
sgdisk -v "$img"

echo "== compress and checksum"
size=$(stat -c %s "$img")
[ "$size" -le $((4 * 1024 * 1024 * 1024)) ] || { echo "raw image exceeds 4 GiB" >&2; exit 1; }
zstd -q -T0 -10 "$img" -o "$img.zst"
( cd "$ART" && sha256sum "$NAME.img" "$NAME.img.zst" > "$NAME.sha256" )
cat > "$ART/$NAME.manifest" <<EOF
image=$NAME.img.zst
raw_size_bytes=$size
zst_size_bytes=$(stat -c %s "$img.zst")
kernel=$krel
$(cat "$out/uboot/versions.txt")
root_partuuid=$ROOT_PARTUUID
uboot_offset_sector=64
rootfs_start_sector=$START_SECTOR
EOF
cat "$ART/$NAME.sha256" "$ART/$NAME.manifest"
