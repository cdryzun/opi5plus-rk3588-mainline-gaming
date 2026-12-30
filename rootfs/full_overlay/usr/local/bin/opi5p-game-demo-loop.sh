#!/usr/bin/env bash
set -u
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
export WAYLAND_DISPLAY="${WAYLAND_DISPLAY:-wayland-0}"
export SDL_VIDEODRIVER=wayland
for _ in $(seq 1 30); do
  [ -S "$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY" ] && break
  sleep 1
done
# shellcheck source=/dev/null
. /opt/mesa-main/mesa-env.sh on panvk
export VK_LAYER_PATH="${VK_LAYER_PATH:+$VK_LAYER_PATH:}/usr/share/vulkan/implicit_layer.d:/usr/share/vulkan/explicit_layer.d"
export MESA_VK_WSI_PRESENT_MODE=immediate
export MANGOHUD=1
export MANGOHUD_CONFIGFILE="${MANGOHUD_CONFIGFILE:-$HOME/.config/MangoHud/MangoHud.conf}"
export SUPERTUXKART_DATADIR=/opt/mgs-stage2/data/stk
export LD_LIBRARY_PATH="/opt/mgs-stage2/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
STATE_DIR="$HOME/.local/state/opi5p-game-demo"
mkdir -p "$STATE_DIR/config/supertuxkart/config-0.10" "$STATE_DIR/cache" "$STATE_DIR/data"
cat > "$STATE_DIR/config/supertuxkart/config-0.10/config.xml" <<'XML'
<?xml version="1.0"?>
<stkconfig version="8">
  <Video
    width="1920"
    height="1080"
    real_width="1920"
    real_height="1080"
    fullscreen="true"
    prev_fullscreen="true"
    render_driver="vulkan"
    vulkan_fullscreen_desktop="true"
    non_ge_fullscreen_desktop="true"
    show_fps="false"
  />
  <GFX
    swap-interval-vsync="0"
  />
</stkconfig>
XML
export XDG_CONFIG_HOME="$STATE_DIR/config"
export XDG_CACHE_HOME="$STATE_DIR/cache"
export XDG_DATA_HOME="$STATE_DIR/data"

PROFILE_SEC=86400
ROTATE_SEC=86340
GRACE_SEC=35
IDLE_STREAK_LIMIT=5

/opt/mgs-stage2/bin/supertuxkart \
  --track=volcano_island \
  --profile-time="$PROFILE_SEC" \
  --no-start-screen \
  --race-now \
  --seed=42 \
  --log=2 &
stk_pid=$!

trap 'kill -9 "$stk_pid" 2>/dev/null || true; exit 0' TERM INT

start_s=$(date +%s)
idle_streak=0
while kill -0 "$stk_pid" 2>/dev/null; do
  sleep 3
  kill -0 "$stk_pid" 2>/dev/null || break
  now_s=$(date +%s)
  elapsed=$((now_s - start_s))
  if [ "$elapsed" -ge "$ROTATE_SEC" ]; then
    echo "[demo-watchdog] rotating 24h session with SIGKILL before C++ singleton teardown (pid=$stk_pid)" >&2
    kill -9 "$stk_pid" 2>/dev/null || true
    wait "$stk_pid" 2>/dev/null || true
    exit 0
  fi
  if [ "$elapsed" -ge "$GRACE_SEC" ] && [ -r /run/opi5p-osd/debug.txt ]; then
    raw_pct=$(sed -n 's/.*raw=\([0-9.]*\)%.*/\1/p' /run/opi5p-osd/debug.txt 2>/dev/null | head -n1)
    if [ -n "$raw_pct" ] && awk -v v="$raw_pct" 'BEGIN{exit !(v < 1.0)}'; then
      idle_streak=$((idle_streak + 1))
      if [ "$idle_streak" -ge "$IDLE_STREAK_LIMIT" ]; then
        echo "[demo-watchdog] detected 15s GPU idle freeze (raw=${raw_pct}%); killing pid=$stk_pid with SIGKILL for immediate recovery" >&2
        kill -9 "$stk_pid" 2>/dev/null || true
        wait "$stk_pid" 2>/dev/null || true
        exit 1
      fi
    else
      idle_streak=0
    fi
  fi
done

wait "$stk_pid"
