#!/usr/bin/env bash
# Create the Debian trixie arm64 base tree at /rootfs/base (privileged container).
# Kernel, firmware and board overlay are added later by build_image.sh so that
# kernel iterations do not repeat the package bootstrap.
set -euo pipefail

BASE=${BASE:-/rootfs/base}
SUITE=${SUITE:-trixie}
MIRROR=${MIRROR:-http://deb.debian.org/debian}
DEFAULT_USER=${DEFAULT_USER:-orangepi}

# Fingerprint user/password configuration without storing password hashes on disk.
users_cfg_stamp=$(printf 'user=%s\nroot_sha256=%s\nuser_sha256=%s\n' \
  "$DEFAULT_USER" \
  "$(printf '%s' "${ROOT_PASSWORD_HASH:-}" | sha256sum | awk '{print $1}')" \
  "$(printf '%s' "${USER_PASSWORD_HASH:-}" | sha256sum | awk '{print $1}')" \
  | sha256sum | awk '{print $1}')

if [ "${FORCE:-0}" != 1 ] && [ -e "$BASE/.stage-bootstrap" ]; then
  if [ ! -f "$BASE/.stage-bootstrap.user" ] || [ "$(cat "$BASE/.stage-bootstrap.user" 2>/dev/null)" != "$DEFAULT_USER" ]; then
    echo "DEFAULT_USER changed (or unrecorded); invalidating full rootfs stages in $BASE to prevent stale UID/sudoers"
    rm -f "$BASE/.complete" "$BASE"/.stage-*
  elif [ ! -f "$BASE/.stage-users.cfg" ] || [ "$(cat "$BASE/.stage-users.cfg" 2>/dev/null)" != "$users_cfg_stamp" ]; then
    echo "users password config changed; invalidating users stage in $BASE"
    rm -f "$BASE/.stage-users" "$BASE/.complete"
  fi
fi

if [ -e "$BASE/.complete" ] && [ "${FORCE:-0}" != 1 ]; then
  echo "base rootfs already complete: $BASE"
  exit 0
fi

pkgs=(
  # core system
  systemd systemd-sysv systemd-resolved systemd-timesyncd udev dbus
  dbus-user-session libpam-systemd systemd-zram-generator kmod
  sudo locales tzdata ca-certificates bash-completion less nano vim-tiny
  procps psmisc htop file zstd xz-utils python3 lsb-release kbd
  # storage and first-boot expansion
  cloud-guest-utils gdisk fdisk parted e2fsprogs dosfstools erofs-utils
  # networking
  openssh-server iproute2 iputils-ping curl wget rsync ethtool iperf3
  iw wpasupplicant wireless-regdb bluez rfkill
  # firmware (rtw89, rtl_bt, rtl_nic); Mali CSF comes from linux-firmware git
  firmware-realtek
  # hardware debug
  pciutils usbutils i2c-tools evtest libdrm-tests drm-info lm-sensors
  alsa-utils v4l-utils
  # graphics stack and compositors
  weston cage xwayland mesa-utils mesa-utils-bin mesa-vulkan-drivers
  vulkan-tools libgl1-mesa-dri libegl1 libgles2 libgbm1
  fonts-dejavu-core
)

if [ "${FORCE:-0}" = 1 ]; then
  rm -f "$BASE/.complete" "$BASE"/.stage-*
fi
# Resumable stages: each stage writes a marker in $BASE.
stage_done() { [ "${FORCE:-0}" != 1 ] && [ -e "$BASE/.stage-$1" ]; }
mark() { date -u +%FT%TZ > "$BASE/.stage-$1"; }
# Run a script in the chroot with working DNS (resolv.conf is a resolved stub link).
net_chroot() {
  mv "$BASE/etc/resolv.conf" "$BASE/etc/resolv.conf.opi5p"
  cp /etc/resolv.conf "$BASE/etc/resolv.conf"
  local rc=0
  chroot "$BASE" /bin/bash -euxo pipefail || rc=$?
  rm -f "$BASE/etc/resolv.conf"
  mv "$BASE/etc/resolv.conf.opi5p" "$BASE/etc/resolv.conf"
  return "$rc"
}

if ! stage_done bootstrap; then
rm -rf "$BASE"
mkdir -p "$(dirname "$BASE")"
mmdebstrap --architectures=arm64 --variant=minbase \
  --components="main contrib non-free non-free-firmware" \
  --include="$(IFS=,; echo "${pkgs[*]}")" \
  --aptopt='APT::Install-Recommends "false"' \
  --customize-hook='echo opi5p-mainline > "$1/etc/hostname"' \
  "$SUITE" "$BASE" "$MIRROR"
printf '%s\n' "$DEFAULT_USER" > "$BASE/.stage-bootstrap.user"
mark bootstrap
fi

if ! stage_done users; then
chroot "$BASE" /usr/bin/env \
  DEFAULT_USER="$DEFAULT_USER" \
  ROOT_PASSWORD_HASH="${ROOT_PASSWORD_HASH:-}" \
  USER_PASSWORD_HASH="${USER_PASSWORD_HASH:-}" \
  /bin/bash -euo pipefail <<'EOF'
sed -i 's/^# *en_US.UTF-8/en_US.UTF-8/' /etc/locale.gen
locale-gen
echo 'LANG=C.UTF-8' > /etc/default/locale
ln -sf /usr/share/zoneinfo/Asia/Shanghai /etc/localtime
echo Asia/Shanghai > /etc/timezone
if id -u "$DEFAULT_USER" >/dev/null 2>&1; then
  usermod -s /bin/bash -aG sudo,video,render,input,audio,plugdev,dialout,systemd-journal "$DEFAULT_USER"
else
  useradd -m -s /bin/bash -G sudo,video,render,input,audio,plugdev,dialout,systemd-journal "$DEFAULT_USER"
fi
if [ -n "${ROOT_PASSWORD_HASH:-}" ]; then
  usermod -p "$ROOT_PASSWORD_HASH" root
else
  passwd -l root
fi
if [ -n "${USER_PASSWORD_HASH:-}" ]; then
  usermod -p "$USER_PASSWORD_HASH" "$DEFAULT_USER"
else
  passwd -l "$DEFAULT_USER"
fi
printf '%s ALL=(ALL) NOPASSWD:ALL\n' "$DEFAULT_USER" > "/etc/sudoers.d/90-$DEFAULT_USER"
chmod 440 "/etc/sudoers.d/90-$DEFAULT_USER"
EOF
printf '%s\n' "$users_cfg_stamp" > "$BASE/.stage-users.cfg"
mark users
fi

# kmsprint/kmstest are not packaged for trixie: build kms++ from source.
if ! stage_done kmsxx; then
net_chroot <<'EOF'
apt-get update
build_deps='git meson ninja-build g++ pkgconf libdrm-dev libfmt-dev'
apt-get install -y --no-install-recommends $build_deps
KMSXX_REF=${KMSXX_REF:-e0d593d298a3590d306bdf850cf0295d078fbf73}
rm -rf /tmp/kmsxx
git clone https://github.com/tomba/kmsxx.git /tmp/kmsxx
git -C /tmp/kmsxx checkout --detach "$KMSXX_REF"
mkdir -p /usr/local/share/doc
git -C /tmp/kmsxx rev-parse HEAD > /usr/local/share/doc/kmsxx.commit
meson setup /tmp/kmsxx/build /tmp/kmsxx --prefix=/usr/local --buildtype=release \
  -Dpykms=disabled -Domap=disabled -Dkmscube=false
ninja -C /tmp/kmsxx/build install
ldconfig
rm -rf /tmp/kmsxx
apt-mark manual $(dpkg-query -W -f='${Package}\n' 'libfmt[0-9]*' 2>/dev/null) || true
apt-get purge -y --auto-remove $build_deps
ldd /usr/local/bin/kmsprint | grep -q 'not found' && exit 1
apt-get clean
EOF
mark kmsxx
fi
rm -rf "$BASE"/var/lib/apt/lists/* "$BASE"/var/cache/apt/*.bin
du -sh "$BASE"
date -u +%FT%TZ > "$BASE/.complete"
