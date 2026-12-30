#!/usr/bin/env bash
# SuperTuxKart profile-mode benchmark (real rendering, Wayland/SDL2). Board-side script.
#
# Usage: run_stk_profile.sh [--pkg-dir DIR] [--outdir DIR] [--renderer opengl|vulkan]
#                           [--track volcano_island] [--time 60] [--screensize 1280x720]
#                           [--seed 42] [--timeout SEC]
# Output: <outdir>/stk_<renderer>.json (also on stdout), raw log <outdir>/stk_<renderer>.log
# Exit:   0 = enough per-frame samples parsed, 1 = failed / no result, 2 = usage/missing files.
#
# Equivalent command (never uses --no-graphics):
#   supertuxkart --track=volcano_island --profile-time=60 --no-start-screen --race-now --seed=42 \
#                --screensize=1280x720 --log=1 --fps-debug
#
# Why --log=1 --fps-debug: ProfileWorld's own "Average FPS" counts 120 Hz physics ticks, not
# rendered frames. With --fps-debug the main loop logs one `dt` per rendered frame; the Python
# parser (parse_stk_profile.py) turns those into avg FPS, 1% low and P99 frame time.
# STK_RENDERER selects the Irrlicht driver through a generated config.xml (`render_driver`):
#   opengl -> GLES2 renderer in this arm64 build (Panfrost GLES), vulkan -> STK "ge" Vulkan renderer.
# The caller must already have sourced mesa-env.sh and exported WAYLAND_DISPLAY/XDG_RUNTIME_DIR.
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
PKG_DIR=${PKG_DIR:-/opt/mgs-stage2}
OUTDIR=""
RENDERER=${STK_RENDERER:-opengl}
TRACK=volcano_island
PTIME=60
SCREEN=1280x720
SEED=42
TMO=""

while [ $# -gt 0 ]; do
  case "$1" in
    --pkg-dir)    PKG_DIR=$2; shift 2 ;;
    --outdir)     OUTDIR=$2; shift 2 ;;
    --renderer)   RENDERER=$2; shift 2 ;;
    --track)      TRACK=$2; shift 2 ;;
    --time)       PTIME=$2; shift 2 ;;
    --screensize) SCREEN=$2; shift 2 ;;
    --seed)       SEED=$2; shift 2 ;;
    --timeout)    TMO=$2; shift 2 ;;
    -h|--help)    sed -n '2,20p' "$0"; exit 0 ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done
case "$RENDERER" in opengl|vulkan) ;; *) echo "renderer must be opengl|vulkan" >&2; exit 2 ;; esac

BIN="$PKG_DIR/bin/supertuxkart"
DATADIR="$PKG_DIR/data/stk"            # must contain data/ (SUPERTUXKART_DATADIR/data/)
[ -x "$BIN" ] || { echo "missing $BIN" >&2; exit 2; }
[ -d "$DATADIR/data/tracks" ] || { echo "missing $DATADIR/data/tracks" >&2; exit 2; }
PARSER="$HERE/parse_stk_profile.py"
[ -f "$PARSER" ] || PARSER="$PKG_DIR/scripts/parse_stk_profile.py"
OUTDIR=${OUTDIR:-$(mktemp -d /tmp/stk.XXXXXX)}
mkdir -p "$OUTDIR" || exit 2
OUTDIR=$(cd "$OUTDIR" && pwd) || exit 2
# game time is real time in graphics mode; loading + shader warm-up come on top
TMO=${TMO:-$((PTIME * 3 + 240))}
LOG="$OUTDIR/stk_${RENDERER}.log"
JSON="$OUTDIR/stk_${RENDERER}.json"

# Private config/cache so repeated runs are reproducible and $HOME is untouched.
WIDTH=${SCREEN%x*}
HEIGHT=${SCREEN#*x}
case "$WIDTH$HEIGHT" in *[!0-9]*|"") echo "invalid --screensize: $SCREEN" >&2; exit 2 ;; esac
XDG="$OUTDIR/stk_home_$RENDERER"
rm -rf "$XDG"; mkdir -p "$XDG/config/supertuxkart/config-0.10" "$XDG/cache" "$XDG/data"
# STK 1.5 reads Video/GFX settings as XML attributes, not child <value=...> elements.
cat > "$XDG/config/supertuxkart/config-0.10/config.xml" <<EOF
<?xml version="1.0"?>
<stkconfig version="8">
  <Video
    width="$WIDTH"
    height="$HEIGHT"
    real_width="$WIDTH"
    real_height="$HEIGHT"
    fullscreen="false"
    prev_fullscreen="false"
    render_driver="$RENDERER"
    vulkan_fullscreen_desktop="false"
    non_ge_fullscreen_desktop="false"
  />
  <GFX
    swap-interval-vsync="0"
  />
</stkconfig>
EOF
export XDG_CONFIG_HOME="$XDG/config" XDG_CACHE_HOME="$XDG/cache" XDG_DATA_HOME="$XDG/data"
export SUPERTUXKART_DATADIR="$DATADIR"
export SDL_VIDEODRIVER=${SDL_VIDEODRIVER:-wayland}
export LD_LIBRARY_PATH="$PKG_DIR/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

T0=$(date +%s)
timeout -k 10 "$TMO" "$BIN" --track="$TRACK" --profile-time="$PTIME" --no-start-screen --race-now \
  --seed="$SEED" --screensize="$SCREEN" --log=1 --fps-debug >"$LOG" 2>&1
RC=$?
T1=$(date +%s)

python3 "$PARSER" "$LOG" --renderer "$RENDERER" --exit-code "$RC" --expected-seconds "$PTIME" > "$JSON.tmp"
PRC=$?
# Record actual renderer in chronological order and require a positive match for the requested backend.
python3 - "$JSON.tmp" "$JSON" "$((T1 - T0))" "$LOG" "$TRACK" "$PTIME" "$SCREEN" "$RENDERER" <<'PY'
import json, re, sys
src, dst, wall, log, track, ptime, scr, want = sys.argv[1:9]
with open(src) as f:
    d = json.load(f)
with open(log, errors="replace") as f:
    txt = f.read()
confirmed_kind = None
actual = "unknown"
gl_use = None
for line in txt.splitlines():
    m_vk = re.search(r"Vulkan renderer:\s*(.+)", line, re.I)
    if m_vk:
        confirmed_kind = "vulkan"
        actual = f"Vulkan renderer: {m_vk.group(1).strip()}"[:160]
        gl_use = None
        continue
    m_gl_use = re.search(r"Using renderer:\s*(OpenGL[^\n]*)", line, re.I)
    if m_gl_use:
        gl_use = m_gl_use.group(1).strip()
        confirmed_kind = "opengl"
        actual = gl_use[:160]
        continue
    m_gl_rnd = re.search(r"IrrDriver:\s*OpenGL renderer:\s*(.+)", line, re.I)
    if m_gl_rnd:
        confirmed_kind = "opengl"
        rnd = m_gl_rnd.group(1).strip()
        actual = f"{rnd} ({gl_use})"[:160] if gl_use else f"OpenGL renderer: {rnd}"[:160]
        continue
fallback = (want == "vulkan" and confirmed_kind == "opengl")
mismatch = (confirmed_kind != want)
if mismatch:
    d["status"] = "fail"
d.update({
    "wall_seconds": int(wall),
    "log": log,
    "track": track,
    "profile_time": int(ptime),
    "screensize": scr,
    "actual_renderer": actual,
    "actual_renderer_kind": confirmed_kind or "unknown",
    "renderer_fallback": fallback,
    "renderer_mismatch": mismatch,
})
with open(dst, "w") as f:
    json.dump(d, f, sort_keys=True)
print(json.dumps(d, sort_keys=True))
if mismatch:
    print(f"ERROR: requested {want!r} renderer but confirmed {confirmed_kind!r} ({actual!r})", file=sys.stderr)
    sys.exit(1)
PY
VRC=$?
rm -f "$JSON.tmp"
if [ "$PRC" -ne 0 ]; then exit "$PRC"; fi
exit "$VRC"
