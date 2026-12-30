#!/usr/bin/env bash
# vkQuake timedemo benchmark (Wayland/SDL2 + Vulkan). Board-side script.
#
# Usage: run_vkquake_timedemo.sh [--pkg-dir DIR] [--outdir DIR] [--width N] [--height N]
#                                [--demo demo1] [--timeout SEC]
# Output: <outdir>/vkquake_timedemo.json (also echoed to stdout), raw log <outdir>/vkquake.log
# Exit:   0 = fps line parsed, 1 = no result (crash / timeout / no GPU), 2 = usage/missing files.
#
# Notes:
#  * "+quit" on the command line is NOT used: Host_Quit_f opens the quit menu while a demo is
#    playing (key_dest != console), so the process would hang forever. Instead this script
#    watches the console output for the "N frames X seconds Y fps" line and then terminates
#    vkquake itself.
#  * Mesa env must already be sourced by the caller (source /opt/mesa-main/mesa-env.sh on);
#    WAYLAND_DISPLAY (and XDG_RUNTIME_DIR) must be provided by the caller.
set -u

PKG_DIR=${PKG_DIR:-/opt/mgs-stage2}
OUTDIR=""
WIDTH=1280
HEIGHT=720
DEMO=demo1
TMO=${VKQUAKE_TIMEOUT:-180}

while [ $# -gt 0 ]; do
  case "$1" in
    --pkg-dir) PKG_DIR=$2; shift 2 ;;
    --outdir)  OUTDIR=$2; shift 2 ;;
    --width)   WIDTH=$2; shift 2 ;;
    --height)  HEIGHT=$2; shift 2 ;;
    --demo)    DEMO=$2; shift 2 ;;
    --timeout) TMO=$2; shift 2 ;;
    -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done

PKG_DIR=$(cd "$PKG_DIR" 2>/dev/null && pwd) || { echo "missing pkg-dir: $PKG_DIR" >&2; exit 2; }
BIN="$PKG_DIR/bin/vkquake"
BASEDIR="$PKG_DIR/data/quake"
[ -x "$BIN" ] || { echo "missing $BIN" >&2; exit 2; }
[ -f "$BASEDIR/id1/pak0.pak" ] || { echo "missing $BASEDIR/id1/pak0.pak" >&2; exit 2; }
OUTDIR=${OUTDIR:-$(mktemp -d /tmp/vkquake.XXXXXX)}
mkdir -p "$OUTDIR" || exit 2
OUTDIR=$(cd "$OUTDIR" && pwd) || exit 2
LOG="$OUTDIR/vkquake.log"
JSON="$OUTDIR/vkquake_timedemo.json"
: > "$LOG"

# vkquake writes its console to stdout; make that line-buffered when piped.
STDBUF=""
command -v stdbuf >/dev/null 2>&1 && STDBUF="stdbuf -oL -eL"

export SDL_VIDEODRIVER=${SDL_VIDEODRIVER:-wayland}
export LD_LIBRARY_PATH="$PKG_DIR/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

# Prepare an isolated basedir so autoexec.cfg reliably triggers timedemo
# without quake.rc's trailing `startdemos` overriding `+timedemo` on argv.
RUN_BASE="$OUTDIR/basedir"
rm -rf "$RUN_BASE"
mkdir -p "$RUN_BASE/id1"
ln -s "$(realpath "$BASEDIR/id1/pak0.pak")" "$RUN_BASE/id1/pak0.pak" || exit 2
cat > "$RUN_BASE/id1/autoexec.cfg" <<EOF
vid_vsync 0
host_maxfps 0
timedemo $DEMO
EOF

T0=$(date +%s.%N)
# shellcheck disable=SC2086
timeout -k 5 "$TMO" $STDBUF "$BIN" -basedir "$RUN_BASE" -width "$WIDTH" -height "$HEIGHT" -window \
  -nosound -nojoy >"$LOG" 2>&1 &
PID=$!

cleanup_vkq() {
  if [ -n "${PID:-}" ] && kill -0 "$PID" 2>/dev/null; then
    kill -TERM "$PID" 2>/dev/null || true
    wait "$PID" 2>/dev/null || true
  fi
}
trap cleanup_vkq EXIT INT TERM

RES=""
while kill -0 "$PID" 2>/dev/null; do
  RES=$(tr -d '\r' < "$LOG" | grep -E '^[[:space:]]*[0-9]+ frames +[0-9.]+ seconds +[0-9.]+ fps' | tail -1 || true)
  [ -n "$RES" ] && break
  sleep 1
done
[ -z "$RES" ] && RES=$(tr -d '\r' < "$LOG" | grep -E '^[[:space:]]*[0-9]+ frames +[0-9.]+ seconds +[0-9.]+ fps' | tail -1 || true)
# Signal outer `timeout` and wait for its own `-k 5` process-group cleanup.
if kill -0 "$PID" 2>/dev/null; then
  kill -TERM "$PID" 2>/dev/null || true
fi
wait "$PID" 2>/dev/null
RC=$?
PID=""
T1=$(date +%s.%N)

FRAMES=""; SECS=""; FPS=""; STATUS=fail
if [ -n "$RES" ]; then
  read -r FRAMES _ SECS _ FPS _ <<<"$RES"
  STATUS=ok
fi
DEVICE=$(tr -d '\r' < "$LOG" | grep -m1 -iE 'Device:|Vulkan Device|GPU' | head -1)
WALL=$(awk -v a="$T0" -v b="$T1" 'BEGIN{printf "%.3f", b-a}')
python3 - "$JSON" "$STATUS" "$DEMO" "$WIDTH" "$HEIGHT" "$FRAMES" "$SECS" "$FPS" "$WALL" "$RC" "$DEVICE" "$LOG" <<'PY'
import json, sys
dst, status, demo, w, h, frames, secs, fps, wall, rc, dev, log = sys.argv[1:13]
doc = {
    "test": "vkquake_timedemo",
    "status": status,
    "demo": demo,
    "width": int(w),
    "height": int(h),
    "frames": int(frames) if frames else None,
    "seconds": float(secs) if secs else None,
    "fps": float(fps) if fps else None,
    "wall_seconds": round(float(wall), 1),
    "exit_code": int(rc),
    "device": dev.strip(),
    "log": log,
}
with open(dst, "w") as f:
    json.dump(doc, f, sort_keys=True)
    f.write("\n")
print(json.dumps(doc, sort_keys=True))
PY
JSON_RC=$?
[ "$JSON_RC" -eq 0 ] || exit "$JSON_RC"
[ "$STATUS" = ok ]
