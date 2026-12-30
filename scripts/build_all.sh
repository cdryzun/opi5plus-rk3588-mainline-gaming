#!/usr/bin/env bash
# Host-side orchestrator on the build server (x86_64 build host). Every compile step runs
# inside opi5p-mainline-builder:trixie; nothing is installed on the host.
# usage: build_all.sh [stage...]   stages: docker fetch patches kernel uboot rootfs image
set -euo pipefail

HOST_WORK=${HOST_WORK:-/var/tmp/opi5p-mainline-gaming}
here=$(cd "$(dirname "$0")/.." && pwd)
export HOST_WORK

stages=("$@")
[ ${#stages[@]} -gt 0 ] || stages=(docker fetch kernel uboot rootfs image)

for s in "${stages[@]}"; do
  echo "=== stage $s"
  case "$s" in
    docker)  docker build -t opi5p-mainline-builder:trixie "$here/docker" ;;
    fetch)   WORK=$HOST_WORK/kernel bash "$here/scripts/fetch_sources.sh" ;;
    patches) bash "$here/scripts/in_builder.sh" gen_patches.sh ;;
    kernel)  bash "$here/scripts/in_builder.sh" build_kernel.sh ;;
    uboot)   bash "$here/scripts/in_builder.sh" build_uboot.sh ;;
    rootfs)  bash "$here/scripts/in_builder.sh" --privileged build_rootfs.sh ;;
    image)   bash "$here/scripts/in_builder.sh" --privileged build_image.sh ;;
    *) echo "unknown stage: $s" >&2; exit 2 ;;
  esac
done
