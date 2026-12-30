#!/usr/bin/env bash
# Download pinned upstream Wine / DXVK / vkd3d-proton releases into $1 (default ./work/dl),
# verify SHA-256 digests against stage3/VERSIONS.md before atomic rename, and print SHA256SUMS.upstream.
set -euo pipefail
DL="${1:-$(dirname "$0")/work/dl}"
WINE_TAG="${WINE_TAG:-11.0}"
DXVK_TAG="${DXVK_TAG:-v3.2.1}"
VKD3D_TAG="${VKD3D_TAG:-v3.2}"

# Pinned upstream digests recorded in platform/mainline_gaming/stage3/VERSIONS.md
if [ "$WINE_TAG" = "11.0" ]; then
  WINE_SHA256="${WINE_SHA256:-632f2c8e9150841c26d277000e76b82c425cd4564bfb050780705b9d37b2567f}"
else
  WINE_SHA256="${WINE_SHA256:-}"
fi
if [ "$DXVK_TAG" = "v3.2.1" ]; then
  DXVK_SHA256="${DXVK_SHA256:-18798917339c189a6b310f7f72a52fb85bbffc3b2c947b7934b5d271e522405c}"
else
  DXVK_SHA256="${DXVK_SHA256:-}"
fi
if [ "$VKD3D_TAG" = "v3.2" ]; then
  VKD3D_SHA256="${VKD3D_SHA256:-48c7bec7ce0846d045d97998a66a9d1a34bc7643ef6dae75a3cb81e810d08d9b}"
else
  VKD3D_SHA256="${VKD3D_SHA256:-}"
fi

mkdir -p "$DL"; cd "$DL"
TMP_FILES=()
cleanup() { [ ${#TMP_FILES[@]} -gt 0 ] && rm -f "${TMP_FILES[@]}" || true; }
trap cleanup EXIT

verify_file() {
  local f=$1 expect=$2
  [ -s "$f" ] || return 1
  if [ -n "$expect" ]; then
    local got
    got=$(sha256sum "$f" | awk '{print $1}')
    [ "$got" = "$expect" ] && return 0
    echo "error: sha256 mismatch for $f (got=$got expected=$expect)" >&2
    return 1
  fi
  if [ "${ALLOW_UNVERIFIED_UPSTREAM:-0}" != 1 ]; then
    echo "error: no expected SHA-256 provided for overridden tag ($f); set *_SHA256 or ALLOW_UNVERIFIED_UPSTREAM=1" >&2
    return 1
  fi
  case "$f" in
    *.tar.xz)  xz -t "$f" ;;
    *.tar.gz)  gzip -t "$f" ;;
    *.tar.zst) zstd -t "$f" >/dev/null ;;
    *) return 0 ;;
  esac
}

get() {
  local url=$1 expect=$2 bn tmp
  bn=$(basename "$url")
  if [ -e "$bn" ]; then
    if verify_file "$bn" "$expect"; then
      return 0
    fi
    echo "warn: removing invalid/incomplete cached archive $bn and re-downloading" >&2
    rm -f "$bn"
  fi
  tmp=".part.$$.$bn"
  TMP_FILES+=("$tmp")
  curl -fL --retry 3 -o "$tmp" "$url"
  verify_file "$tmp" "$expect"
  mv -f "$tmp" "$bn"
}

WINE_FILE="wine-${WINE_TAG}-amd64.tar.xz"
DXVK_FILE="dxvk-${DXVK_TAG#v}.tar.gz"
VKD3D_FILE="vkd3d-proton-${VKD3D_TAG#v}.tar.zst"

get "https://github.com/Kron4ek/Wine-Builds/releases/download/${WINE_TAG}/${WINE_FILE}" "$WINE_SHA256"
get "https://github.com/doitsujin/dxvk/releases/download/${DXVK_TAG}/${DXVK_FILE}" "$DXVK_SHA256"
get "https://github.com/HansKristian-Work/vkd3d-proton/releases/download/${VKD3D_TAG}/${VKD3D_FILE}" "$VKD3D_SHA256"
sha256sum "$WINE_FILE" "$DXVK_FILE" "$VKD3D_FILE" | tee SHA256SUMS.upstream
