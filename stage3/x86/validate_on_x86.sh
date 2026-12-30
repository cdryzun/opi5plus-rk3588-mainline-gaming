#!/usr/bin/env bash
# Validate the assets on an x86-64 host (no emulation): import the pruned rootfs as a docker image, add Xvfb + lavapipe,
# then run setup_prefix.sh + run_demo.sh natively. Proves rootfs library completeness, DXVK/vkd3d-proton wiring and the
# test programs; it does NOT prove Box64/FEX behaviour. Needs docker + the artifacts in out/.
#   ./validate_on_x86.sh            # from this directory, on the x86 build host
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; cd "$HERE"
IMG=mgs-x86-validate:trixie
RT_IMG=mgs-x86-rt:import
tar -C work/rootfs-build/pk -c . | docker import - "$RT_IMG" >/dev/null

echo "== 1) ldd audit of core Wine unix libs against UNMODIFIED pruned rootfs"
docker run --rm -v "$HERE/work/pkg/mgs-x86:/opt/mgs-x86:ro" "$RT_IMG" bash -euc '
  export LD_LIBRARY_PATH=/opt/mgs-x86/wine/lib/wine/x86_64-unix
  for f in /opt/mgs-x86/wine/bin/wine /opt/mgs-x86/wine/bin/wineserver \
           /opt/mgs-x86/wine/lib/wine/x86_64-unix/{ntdll,win32u,winex11,winewayland,winevulkan,opengl32,winepulse,winealsa,dwrite,bcrypt,crypt32,ws2_32}.so; do
    if [ ! -e "$f" ]; then echo "MISSING target file: $f" >&2; exit 1; fi
    if ! ldd_out=$(ldd "$f" 2>&1); then
      echo "ERROR: ldd failed for $f:" >&2
      echo "$ldd_out" >&2
      exit 1
    fi
    miss=$(printf "%s\n" "$ldd_out" | grep "not found" || true)
    if [ -n "$miss" ]; then echo "MISSING in $f:"; echo "$miss"; exit 1; fi
  done
  echo "OK: all core Wine unix binaries/libs resolved cleanly against pruned rootfs"
'

echo "== 2) build throwaway validation image (+Xvfb +lavapipe)"
printf 'FROM %s\nENV DEBIAN_FRONTEND=noninteractive PATH=/usr/sbin:/usr/bin:/sbin:/bin\nRUN apt-get update -qq && apt-get -f install -y --no-install-recommends >/dev/null && apt-get install -y --no-install-recommends xvfb xauth mesa-vulkan-drivers vulkan-tools zstd python3 jq >/dev/null && rm -rf /var/lib/apt/lists/*\n' "$RT_IMG" | docker build -q -t "$IMG" - >/dev/null

mkdir -p "$HERE/work/validate"
docker run --rm -v "$HERE/out:/out:ro" -v "$HERE/work/validate:/v" "$IMG" bash -euc '
  rm -rf /opt/mgs-x86 /v/prefix; zstd -dc /out/wine-dxvk-vkd3d-x86_64.tar.zst | tar -C /opt -x
  cd /opt/mgs-x86
  (Xvfb :99 -screen 0 1024x768x24 >/dev/null 2>&1 &) ; sleep 2
  export DISPLAY=:99 VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json LP_NUM_THREADS=2
  echo "== 3) setup_prefix"
  ./setup_prefix.sh --runner native /v/prefix
  fail_count=0
  for api in d3d9 d3d11 d3d12; do
    echo "== 4) demo: $api"
    demo_rc=0
    demo_out=$(./run_demo.sh --runner native --prefix /v/prefix "$api" 3) || demo_rc=$?
    echo "$demo_out"
    if [ "$demo_rc" -ne 0 ]; then
      echo "FAIL: $api exited rc=$demo_rc" >&2
      fail_count=$((fail_count + 1))
    elif ! python3 -c "import json,sys; d=json.loads(sys.argv[1]); assert d.get(\"exit\")==0 and (d.get(\"frames\") or 0)>0, d" "$demo_out"; then
      echo "FAIL: $api returned invalid/zero-frame JSON" >&2
      fail_count=$((fail_count + 1))
    fi
  done
  echo "== 5) vkd3d_vk_ext_probe.sh (lavapipe)"
  probe_rc=0
  probe_out=$(./vkd3d_vk_ext_probe.sh) || probe_rc=$?
  echo "$probe_out"
  if [ "$probe_rc" -ne 0 ]; then
    echo "FAIL: vkd3d_vk_ext_probe.sh exited rc=$probe_rc" >&2
    fail_count=$((fail_count + 1))
  fi
  if [ "$fail_count" -ne 0 ]; then
    echo "VALIDATION FAILED: $fail_count step(s) failed" >&2
    exit 1
  fi
'
