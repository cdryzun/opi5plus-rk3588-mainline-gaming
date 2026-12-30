# Cross build environment for the Orange Pi 5 Plus mainline Linux base image.
# Debian trixie host; arm64 rootfs is produced with mmdebstrap and relies on the
# build host kernel binfmt_misc qemu-aarch64 entry registered with the F flag.
FROM debian:trixie

ENV DEBIAN_FRONTEND=noninteractive LANG=C.UTF-8

RUN apt-get update && apt-get install -y --no-install-recommends \
        bc bison build-essential ca-certificates cpio curl device-tree-compiler \
        dosfstools e2fsprogs fdisk file flex gcc-aarch64-linux-gnu git gdisk \
        kmod libelf-dev libgnutls28-dev libssl-dev mmdebstrap debootstrap \
        openssh-client parted python3 python3-dev python3-pyelftools python3-setuptools \
        qemu-user-static rsync swig u-boot-tools uuid-runtime xz-utils zstd \
        arch-test debian-archive-keyring pahole \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /work
