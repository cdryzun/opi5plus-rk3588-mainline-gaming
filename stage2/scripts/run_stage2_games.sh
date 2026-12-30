#!/usr/bin/env bash
# Stage 2 native-ARM64 game / emulator benchmark driver (board side, plain bash + python3).
#
# Usage: run_stage2_games.sh [--outdir DIR] [--pkg-dir DIR] [--only LIST] [--stk-time SEC]
#   --outdir   result directory (default /var/tmp/stage2-<timestamp>); gets stage2_results.json + raw logs
#   --pkg-dir  extracted package prefix (default /opt/mgs-stage2)
#   --only     comma list of: vkquake,stk_opengl,stk_vulkan,ppsspp  (default: all)
#   --stk-time STK --profile-time seconds (default 60)
#   --ppsspp-graphics vulkan|software   (software only for off-board self tests)
# Caller provides: WAYLAND_DISPLAY (+ XDG_RUNTIME_DIR) of a running compositor (vkquake, stk need it).
# Mesa is enabled with: source /opt/mesa-main/mesa-env.sh on   (skipped with a warning if absent)
#
# Exit code: 0 = script ran to the end (look at per-item status), 3 = precondition failed (disk).
# Items never abort the run; every item has its own timeout and is recorded even if it fails.
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
PKG_DIR=${PKG_DIR:-/opt/mgs-stage2}
OUTDIR=""
ONLY="vkquake,stk_opengl,stk_vulkan,ppsspp"
STK_TIME=60
PPSSPP_GFX=vulkan
MIN_FREE_KIB=$((5 * 1024 * 1024))

while [ $# -gt 0 ]; do
  case "$1" in
    --outdir)   OUTDIR=$2; shift 2 ;;
    --pkg-dir)  PKG_DIR=$2; shift 2 ;;
    --only)     ONLY=$2; shift 2 ;;
    --stk-time) STK_TIME=$2; shift 2 ;;
    --ppsspp-graphics) PPSSPP_GFX=$2; shift 2 ;;
    -h|--help)  sed -n '2,16p' "$0"; exit 0 ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done

[ -n "$ONLY" ] || { echo "--only must not be empty" >&2; exit 2; }
IFS=',' read -r -a _stage2_only <<< "$ONLY"
for _it in "${_stage2_only[@]}"; do
  case "$_it" in
    vkquake|stk_opengl|stk_vulkan|ppsspp) ;;
    *) echo "unknown --only item: '${_it}' (allowed: vkquake,stk_opengl,stk_vulkan,ppsspp)" >&2; exit 2 ;;
  esac
done

SCRIPTS="$PKG_DIR/scripts"
[ -d "$SCRIPTS" ] || SCRIPTS="$HERE"
OUTDIR=${OUTDIR:-/var/tmp/stage2-$(date +%Y%m%d-%H%M%S)}
if [ -e "$OUTDIR" ]; then
  for marker in stage2_results.json stage2.log df_root.txt system_before.txt system_after.txt items raw; do
    if [ -e "$OUTDIR/$marker" ]; then
      echo "FATAL: output directory $OUTDIR already contains previous run artifact ($marker); refusing to overwrite" >&2
      exit 2
    fi
  done
fi
mkdir -p "$OUTDIR/raw" || { echo "cannot create $OUTDIR" >&2; exit 2; }
ITEMS_DIR="$OUTDIR/items"; mkdir -p "$ITEMS_DIR"
log() { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*" | tee -a "$OUTDIR/stage2.log" >&2; }

# ---- precondition: >= 5 GiB free on / ---------------------------------------------------------
AVAIL_KIB=$(df -Pk / | awk 'NR==2{print $4}')
df -h / | tee "$OUTDIR/df_root.txt" >&2
if [ "${AVAIL_KIB:-0}" -lt "$MIN_FREE_KIB" ]; then
  log "FATAL: only $((AVAIL_KIB / 1024)) MiB free on / (< 5 GiB); aborting"
  printf '{"status":"aborted","reason":"insufficient_disk","root_avail_kib":%s}\n' "${AVAIL_KIB:-0}" > "$OUTDIR/stage2_results.json"
  exit 3
fi

# ---- Mesa environment (provided by the Stage 1 package) -------------------------------------
if [ -r /opt/mesa-main/mesa-env.sh ]; then
  # shellcheck disable=SC1091
  set +u; . /opt/mesa-main/mesa-env.sh on; set -u
  log "mesa-env on: VK_ICD_FILENAMES=${VK_ICD_FILENAMES:-<unset>}"
else
  log "WARN: /opt/mesa-main/mesa-env.sh not found, using system Mesa"
fi
export XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}
if [ -z "${WAYLAND_DISPLAY:-}" ]; then
  log "WARN: WAYLAND_DISPLAY not set; vkquake/stk items will fail (ppsspp headless is unaffected)"
fi

# ---- system counters -----------------------------------------------------------------------
vmstat_get() { awk -v k="$1" '$1==k{print $2}' /proc/vmstat; }
oom_count() {
  { dmesg 2>/dev/null || journalctl -k --no-pager 2>/dev/null || true; } \
    | grep -ciE 'out of memory|oom-kill|oom_reaper|killed process' || true
}
have_gtime=0; [ -x /usr/bin/time ] && /usr/bin/time -v true >/dev/null 2>&1 && have_gtime=1
HAD_INTERNAL_ERR=0
EXPECTED_ITEMS=()

# run_item NAME TIMEOUT_SEC CMD...
#   writes $ITEMS_DIR/NAME.json = wrapper metrics (+ "result": <json emitted by the command, if any>)
run_item() {
  local name=$1 tmo=$2; shift 2
  EXPECTED_ITEMS+=("$name")
  local raw="$OUTDIR/raw/$name"; mkdir -p "$raw"
  local swin0 swout0 oom0 t0 t1 rc rss=null
  swin0=$(vmstat_get pswpin); swout0=$(vmstat_get pswpout); oom0=$(oom_count)
  log "BEGIN $name (timeout ${tmo}s): $*"
  t0=$(date +%s)
  if [ "$have_gtime" = 1 ]; then
    timeout -k 10 "$tmo" /usr/bin/time -v -o "$raw/time.txt" "$@" > "$raw/stdout.txt" 2> "$raw/stderr.txt"
  else
    timeout -k 10 "$tmo" "$@" > "$raw/stdout.txt" 2> "$raw/stderr.txt"
  fi
  rc=$?
  t1=$(date +%s)
  [ -r "$raw/time.txt" ] && rss=$(awk -F: '/Maximum resident set size/{gsub(/ /,"",$2); print $2}' "$raw/time.txt")
  case "$rss" in ""|*[!0-9]*) rss=null ;; esac
  if ! python3 - "$ITEMS_DIR/$name.json" "$name" "$rc" "$((t1 - t0))" "$tmo" \
    "$(( $(vmstat_get pswpin) - swin0 ))" "$(( $(vmstat_get pswpout) - swout0 ))" \
    "$(( $(oom_count) - oom0 ))" "$rss" "$raw/stdout.txt" <<'PY'
import json, sys
path, name, rc, dur, tmo, swin, swout, oom, rss, stdout = sys.argv[1:11]
rc = int(rc)
item = {
    "name": name, "exit_code": rc, "timed_out": rc in (124, 137),
    "duration_s": int(dur), "timeout_s": int(tmo),
    "swap_in_pages": int(swin), "swap_out_pages": int(swout),
    "oom_events_delta": int(oom),
    "peak_rss_kib": None if rss == "null" else int(rss),
}
res = []
try:
    for line in open(stdout, errors="replace"):
        line = line.strip()
        if line.startswith("{") and line.endswith("}"):
            try:
                res.append(json.loads(line))
            except ValueError:
                pass
except OSError:
    pass
if res:
    item["result"] = res[0] if len(res) == 1 else res
    item["status"] = "ok" if rc == 0 else "fail"
else:
    item["status"] = "fail" if rc else "no_result"
with open(path, "w") as f:
    json.dump(item, f, indent=2, sort_keys=True)
print("  -> %s exit=%d status=%s dur=%ss rss=%s KiB" % (name, rc, item["status"], dur, item["peak_rss_kib"]))
PY
  then
    log "ERROR: failed to serialize $ITEMS_DIR/$name.json"
    HAD_INTERNAL_ERR=1
  fi
  log "END   $name rc=$rc"
}

want() { case ",$ONLY," in *",$1,"*) return 0 ;; esac; return 1; }

# ---- baseline snapshots -----------------------------------------------------------------------
{
  echo "== uname";  uname -a
  echo "== meminfo"; head -3 /proc/meminfo
  echo "== swap";   swapon --show 2>/dev/null || cat /proc/swaps
  echo "== zram";   for z in /sys/block/zram*; do [ -d "$z" ] && { echo "$z"; cat "$z/mm_stat" 2>/dev/null; }; done
  echo "== loadavg"; cat /proc/loadavg
} > "$OUTDIR/system_before.txt" 2>&1
SWIN_ALL0=$(vmstat_get pswpin); SWOUT_ALL0=$(vmstat_get pswpout); OOM_ALL0=$(oom_count)
T_ALL0=$(date +%s)

# ---- items (each keeps going on failure) -------------------------------------------------------
if want vkquake; then
  run_item vkquake_timedemo 300 "$SCRIPTS/run_vkquake_timedemo.sh" --pkg-dir "$PKG_DIR" --outdir "$OUTDIR/raw/vkquake_timedemo"
fi
if want stk_opengl; then
  run_item stk_opengl $((STK_TIME * 3 + 300)) "$SCRIPTS/run_stk_profile.sh" --pkg-dir "$PKG_DIR" --outdir "$OUTDIR/raw/stk_opengl" \
    --renderer opengl --time "$STK_TIME"
fi
if want stk_vulkan; then
  run_item stk_vulkan $((STK_TIME * 3 + 300)) "$SCRIPTS/run_stk_profile.sh" --pkg-dir "$PKG_DIR" --outdir "$OUTDIR/raw/stk_vulkan" \
    --renderer vulkan --time "$STK_TIME"
fi
if want ppsspp; then
  # the script applies `timeout 90` to every PPSSPPHeadless invocation itself; this is the group cap
  run_item ppsspp_vulkan 900 "$SCRIPTS/run_ppsspp_vulkan.sh" --pkg-dir "$PKG_DIR" --outdir "$OUTDIR/raw/ppsspp_vulkan" --graphics "$PPSSPP_GFX"
fi

# ---- aggregate --------------------------------------------------------------------------------
{
  echo "== meminfo"; head -3 /proc/meminfo
  echo "== swap";   swapon --show 2>/dev/null || cat /proc/swaps
  echo "== zram";   for z in /sys/block/zram*; do [ -d "$z" ] && { echo "$z"; cat "$z/mm_stat" 2>/dev/null; }; done
  echo "== dmesg oom/gpu"; { dmesg 2>/dev/null || true; } | grep -iE 'out of memory|oom-kill|panthor|panfrost|gpu.*fault|mali' | tail -40
} > "$OUTDIR/system_after.txt" 2>&1

EXPECTED_CSV=$(IFS=,; echo "${EXPECTED_ITEMS[*]}")
if ! python3 - "$OUTDIR" "$PKG_DIR" "$(( $(date +%s) - T_ALL0 ))" \
  "$(( $(vmstat_get pswpin) - SWIN_ALL0 ))" "$(( $(vmstat_get pswpout) - SWOUT_ALL0 ))" "$(( $(oom_count) - OOM_ALL0 ))" \
  "$EXPECTED_CSV" <<'PY'
import glob, json, os, platform, sys, time
outdir, pkg, dur, swin, swout, oom, expected_csv = sys.argv[1:8]
expected = [x for x in expected_csv.split(",") if x]
items = []
for p in sorted(glob.glob(os.path.join(outdir, "items", "*.json"))):
    with open(p) as f:
        items.append(json.load(f))
found = {i.get("name") for i in items}
missing = [name for name in expected if name not in found]
st = os.statvfs("/")
doc = {
    "stage": "stage2-games",
    "status": "incomplete" if missing else "completed",
    "missing_items": missing,
    "date": time.strftime("%Y-%m-%dT%H:%M:%S%z"),
    "kernel": platform.release(), "machine": platform.machine(),
    "pkg_dir": pkg,
    "env": {k: os.environ.get(k, "") for k in ("WAYLAND_DISPLAY", "VK_ICD_FILENAMES", "LD_LIBRARY_PATH", "MESA_LOADER_DRIVER_OVERRIDE")},
    "root_avail_mib_after": st.f_bavail * st.f_frsize // 1048576,
    "total_duration_s": int(dur),
    "total_swap_in_pages": int(swin), "total_swap_out_pages": int(swout),
    "total_oom_events_delta": int(oom),
    "items": items,
    "summary": {i["name"]: i["status"] for i in items},
}
dst = os.path.join(outdir, "stage2_results.json")
tmp = dst + ".tmp"
with open(tmp, "w") as f:
    json.dump(doc, f, indent=2, sort_keys=True)
    f.flush()
    os.fsync(f.fileno())
os.replace(tmp, dst)
print(json.dumps(doc["summary"], sort_keys=True))
if missing:
    print("ERROR: missing item JSON files for: %s" % ", ".join(missing), file=sys.stderr)
    sys.exit(1)
PY
then
  log "ERROR: failed to aggregate $OUTDIR/stage2_results.json (or missing item results)"
  exit 1
fi
if [ "$HAD_INTERNAL_ERR" -ne 0 ]; then
  log "ERROR: one or more item result writers failed; see $OUTDIR/stage2.log"
  exit 1
fi
log "results: $OUTDIR/stage2_results.json   raw logs: $OUTDIR/raw"
exit 0
