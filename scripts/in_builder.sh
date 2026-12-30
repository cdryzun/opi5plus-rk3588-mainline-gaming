#!/usr/bin/env bash
# Run a repro script inside the trixie builder container.
# usage: in_builder.sh [--privileged] <script> [args...]
set -euo pipefail

HOST_WORK=${HOST_WORK:-/var/tmp/opi5p-mainline-gaming}
REPRO_HOST=${REPRO_HOST:-$(cd "$(dirname "$0")/.." && pwd)}
IMAGE=${IMAGE:-opi5p-mainline-builder:trixie}
extra=()
if [ "${1:-}" = --privileged ]; then
  extra+=(--privileged)
  shift
fi
script=$1
shift

if [ -n "${AUTHORIZED_KEYS_FILE:-}" ]; then
  if [ ! -r "$AUTHORIZED_KEYS_FILE" ]; then
    echo "in_builder: AUTHORIZED_KEYS_FILE not readable: $AUTHORIZED_KEYS_FILE" >&2
    exit 1
  fi
  AUTHORIZED_KEYS_FILE="$(cd "$(dirname "$AUTHORIZED_KEYS_FILE")" && pwd)/$(basename "$AUTHORIZED_KEYS_FILE")"
  extra+=(-v "$AUTHORIZED_KEYS_FILE:/tmp/host_authorized_keys:ro" -e AUTHORIZED_KEYS_FILE=/tmp/host_authorized_keys)
fi

exec docker run --rm "${extra[@]}" \
  -e WORK=/work -e REPRO=/work/repro -e KVER -e JOBS -e FORCE \
  -e DEFAULT_USER -e ROOT_PASSWORD_HASH -e USER_PASSWORD_HASH -e ALLOW_NO_SSH_LOGIN \
  -v "$HOST_WORK/kernel:/work" \
  -v "$REPRO_HOST:/work/repro" \
  -v "$HOST_WORK/rootfs:/rootfs" \
  -v "$HOST_WORK/artifacts:/artifacts" \
  -w /work/repro \
  "$IMAGE" bash "scripts/$script" "$@"
