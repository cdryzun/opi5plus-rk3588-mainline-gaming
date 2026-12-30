#!/usr/bin/env bash
# run_stage3_translation.sh - unattended Stage 3 bench on the Orange Pi 5 Plus (RK3588, 4 GB RAM, Debian trixie arm64).
#
#   Gamescope (Wayland backend only, FSR 720p->1080p)  +  Box64 vs FEX-Emu running Wine + DXVK (d3d9/d3d11)
#   +  vkd3d-proton (d3d12) probe  +  Vulkan extension gap report.
#
# Every item has its own timeout, a failing item never stops the run, Gamescope items share a 30 min stop-loss budget.
# Output (OUT dir): stage3_results.json, run.log, logs/<item>.log, logs/<item>.time, mem_<item>.csv, dmesg_*.txt
#
# Usage: run_stage3_translation.sh [--outdir DIR] [--seconds N] [--items a,b,c] [--gs-total SEC] [--gs-backend auto|wayland|headless] [--list] [-h]
# Env  : MGS3 (/opt/mgs-stage3)  MGSX86 (/opt/mgs-x86)  ROOTFS_IMG (/var/lib/mgs/fex-rootfs-x86_64.erofs)
#        ROOTFS_MNT (/mnt/x86root)  MESA_ENV (/opt/mesa-main/mesa-env.sh)  GS_APP="<cmd>" (native app under Gamescope)
#        DEMO_SECONDS (30)  GS_TOTAL_SECONDS (1800)  MIN_FREE_GIB (5)  PREFIX_DIR (/var/lib/mgs)
# Exit : 0 = ran to the end (inspect JSON for per-item status), 2 = precondition failed (disk < MIN_FREE_GIB), 3 = bad usage
set -u -o pipefail

MGS3=${MGS3:-/opt/mgs-stage3}
MGSX86=${MGSX86:-/opt/mgs-x86}
ROOTFS_IMG=${ROOTFS_IMG:-/var/lib/mgs/fex-rootfs-x86_64.erofs}
ROOTFS_MNT=${ROOTFS_MNT:-/mnt/x86root}
MESA_ENV=${MESA_ENV:-/opt/mesa-main/mesa-env.sh}
PREFIX_DIR=${PREFIX_DIR:-/var/lib/mgs}
MIN_FREE_GIB=${MIN_FREE_GIB:-5}
SECS=${DEMO_SECONDS:-30}
GS_TOTAL=${GS_TOTAL_SECONDS:-1800}
GS_BACKEND=${GS_BACKEND:-auto}
OUT=${OUT:-/var/log/mgs-stage3/$(date +%Y%m%d-%H%M%S)}
ALL_ITEMS=gamescope_native,prefix_box64,prefix_fex,box64_d3d9,box64_d3d11,fex_d3d9,fex_d3d11,vkext_probe,box64_d3d12,fex_d3d12
ITEMS=$ALL_ITEMS

usage() { sed -n 2,17p "$0"; }
while [ $# -gt 0 ]; do
  case "$1" in
    --outdir) OUT=$2; shift 2;;
    --seconds) SECS=$2; shift 2;;
    --items) ITEMS=$2; shift 2;;
    --gs-total) GS_TOTAL=$2; shift 2;;
    --gs-backend) GS_BACKEND=$2; shift 2;;
    --list) echo "$ALL_ITEMS" | tr ',' '\n'; exit 0;;
    -h|--help) usage; exit 0;;
    *) echo "unknown option: $1" >&2; usage >&2; exit 3;;
  esac
done
case "$SECS" in *[!0-9]*|"") echo "--seconds must be a positive integer" >&2; exit 3;; esac
case "$GS_TOTAL" in *[!0-9]*|"") echo "--gs-total must be a positive integer" >&2; exit 3;; esac
SECS=$((10#$SECS))
GS_TOTAL=$((10#$GS_TOTAL))
[ "$SECS" -gt 0 ] || { echo "--seconds must be > 0" >&2; exit 3; }
[ "$GS_TOTAL" -gt 0 ] || { echo "--gs-total must be > 0" >&2; exit 3; }
case "$GS_BACKEND" in auto|wayland|headless) ;; *) echo "--gs-backend must be auto|wayland|headless" >&2; exit 3;; esac
[ -n "$ITEMS" ] || { echo "--items must not be empty" >&2; exit 3; }
IFS=',' read -r -a _stage3_items <<< "$ITEMS"
for _it in "${_stage3_items[@]}"; do
  case ",$ALL_ITEMS," in
    *",$_it,"*) [ -n "$_it" ] || { echo "empty entry in --items" >&2; exit 3; } ;;
    *) echo "unknown --items entry: '${_it}' (allowed: $ALL_ITEMS)" >&2; exit 3 ;;
  esac
done

if [ -e "$OUT" ]; then
  for marker in stage3_results.json items.jsonl run.log dmesg_before.txt sysinfo_before.txt logs fexconf; do
    if [ -e "$OUT/$marker" ]; then
      echo "FATAL: output directory $OUT already contains previous run artifact ($marker); refusing to overwrite" >&2
      exit 3
    fi
  done
fi
mkdir -p "$OUT/logs" || { echo "cannot create $OUT" >&2; exit 3; }
RUNLOG=$OUT/run.log
log() { printf '%s %s\n' "$(date +%H:%M:%S)" "$*" | tee -a "$RUNLOG" >&2; }
now() { date +%s; }
now_ns() {
  if command -v python3 >/dev/null 2>&1; then
    python3 -c 'import time; print(time.monotonic_ns())'
  else
    date +%s%N
  fi
}
want() { case ",$ITEMS," in *",$1,"*) return 0;; esac; return 1; }
jstr() { printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' | tr -d '\000-\037'; }

# ------------------------------------------------------------------ counters
vm() { awk -v k="$1" '$1==k{print $2}' /proc/vmstat 2>/dev/null; }
zram_stat() { # prints "orig_bytes compr_bytes used_bytes" summed over zram devices
  local o=0 c=0 u=0 f a b d
  for f in /sys/block/zram*/mm_stat; do
    [ -r "$f" ] || continue
    read -r a b d _ < "$f" && { o=$((o + a)); c=$((c + b)); u=$((u + d)); }
  done
  echo "$o $c $u"
}
oom_count() { dmesg 2>/dev/null | grep -ciE 'out of memory|oom-kill|oom_reaper|Killed process' || true; }
mem_kb() { awk -v k="$1" '$1==k":"{print $2}' /proc/meminfo; }
temp_max() { # millidegC max over thermal zones
  local m=0 t z
  for z in /sys/class/thermal/thermal_zone*/temp; do t=$(cat "$z" 2>/dev/null) || continue; [ "${t:-0}" -gt "$m" ] && m=$t; done
  echo "$m"
}

RESULTS=$OUT/items.jsonl; : > "$RESULTS"; FRAMES=; EXTRA_JSON=
INNER_STATUS_FILE=; INNER_LOG_FILE=
GS_ACCUM_NS=0; GS_STOPLOSS_HIT=0
gs_remaining() {
  local used_s=$(( (GS_ACCUM_NS + 999999999) / 1000000000 ))
  echo $(( GS_TOTAL - used_s ))
}

ACTIVE_SAMPLER_PID=
ACTIVE_COMP_PID=
OWNED_EROFS_MOUNT=0
cleanup_owned() {
  if [ -n "${ACTIVE_SAMPLER_PID:-}" ]; then
    kill "$ACTIVE_SAMPLER_PID" 2>/dev/null || true
    wait "$ACTIVE_SAMPLER_PID" 2>/dev/null || true
    ACTIVE_SAMPLER_PID=
  fi
  if [ -n "${ACTIVE_COMP_PID:-}" ]; then
    kill "$ACTIVE_COMP_PID" 2>/dev/null || true
    wait "$ACTIVE_COMP_PID" 2>/dev/null || true
    ACTIVE_COMP_PID=
  fi
  if [ "${OWNED_EROFS_MOUNT:-0}" = 1 ] && mountpoint -q "$ROOTFS_MNT" 2>/dev/null; then
    umount "$ROOTFS_MNT" 2>/dev/null || true
    OWNED_EROFS_MOUNT=0
  fi
}
trap cleanup_owned EXIT
trap 'cleanup_owned; exit 130' INT TERM

# parse_demo_json <log> -> prints "<valid 0|1>\t<fps_or_null>\t<exit_or_null>\t<frames_or_null>\t<raw_json_or_null>"
parse_demo_json() {
  local lg=$1
  if command -v python3 >/dev/null 2>&1; then
    python3 - "$lg" <<'PY'
import json, re, sys
try:
    txt = open(sys.argv[1], errors="replace").read()
except OSError:
    print("0\tnull\tnull\tnull\tnull")
    sys.exit(0)
objs = re.findall(r'^\{.*\}$', txt, flags=re.M)
for s in reversed(objs):
    try:
        d = json.loads(s)
    except Exception:
        continue
    if "exit" in d or "frames" in d or "fps" in d or "api" in d:
        fps = "null" if d.get("fps") in (None, "") else str(d.get("fps"))
        ex = "null" if d.get("exit") in (None, "") else str(d.get("exit"))
        fr = "null" if d.get("frames") in (None, "") else str(d.get("frames"))
        ok = "1" if (d.get("exit") == 0 and (d.get("frames") or 0) > 0) else "0"
        print(f"{ok}\t{fps}\t{ex}\t{fr}\t{json.dumps(d, separators=(',', ':'))}")
        sys.exit(0)
print("0\tnull\tnull\tnull\tnull")
PY
  else
    printf '0\tnull\tnull\tnull\tnull\n'
  fi
}

# run_item <name> <timeout_s> <uses_gamescope 0|1> <cmd...>
# Appends one JSON line to items.jsonl. Sets LAST_RC / LAST_LOG / LAST_DEMO_OK.
LAST_DEMO_OK=0
run_item() {
  local name=$1 to=$2 gs=$3; shift 3
  local lg=$OUT/logs/$name.log tm=$OUT/logs/$name.time csv=$OUT/mem_$name.csv status=ok note=""
  local expect_demo=${EXPECT_DEMO:-0} kill_grace=15
  local inner_status_file=${INNER_STATUS_FILE:-} inner_log_file=${INNER_LOG_FILE:-}
  LAST_LOG=$lg
  LAST_DEMO_OK=0
  if [ "$gs" = 1 ]; then
    local rem; rem=$(gs_remaining)
    if [ "$rem" -le 5 ]; then
      GS_STOPLOSS_HIT=1
      log "[$name] SKIP: Gamescope 30 min stop-loss budget exhausted"
      printf '{"name":"%s","status":"skipped","note":"gamescope stop-loss budget exhausted","exit_code":null,"duration_s":0}\n' "$name" >> "$RESULTS"; return 124
    fi
    if [ $((to + kill_grace)) -gt "$rem" ]; then
      kill_grace=$(( rem / 4 ))
      [ "$kill_grace" -lt 1 ] && kill_grace=1
      [ "$kill_grace" -gt 15 ] && kill_grace=15
      to=$(( rem - kill_grace ))
      if [ "$to" -lt 1 ]; then
        GS_STOPLOSS_HIT=1
        log "[$name] SKIP: Gamescope stop-loss budget (${rem}s) too small for timeout + kill grace"
        printf '{"name":"%s","status":"skipped","note":"gamescope stop-loss budget exhausted","exit_code":null,"duration_s":0}\n' "$name" >> "$RESULTS"; return 124
      fi
      note="timeout (${to}s + ${kill_grace}s kill grace) clipped to remaining gamescope budget (${rem}s)"
    fi
  fi
  log "[$name] start (timeout ${to}s, kill_grace ${kill_grace}s): $*"
  local pi0 po0 pi1 po1 z0 z1 oom0 oom1 t0 t1 tns0 tns1 dur_s rc tmax0 tmax1
  pi0=$(vm pswpin); po0=$(vm pswpout); z0=$(zram_stat); oom0=$(oom_count); tmax0=$(temp_max)
  # columns: epoch, MemAvailable kB, SwapFree kB, zram used bytes, biggest single-process RSS kB (fallback when /usr/bin/time is missing)
  ( while :; do printf '%s,%s,%s,%s,%s\n' "$(now)" "$(mem_kb MemAvailable)" "$(mem_kb SwapFree)" "$(zram_stat | cut -d' ' -f3)" "$(ps -eo rss= --sort=-rss 2>/dev/null | head -n1 | tr -d ' ')"; sleep 1; done ) > "$csv" 2>/dev/null &
  local sp=$!
  ACTIVE_SAMPLER_PID=$sp
  t0=$(now); tns0=$(now_ns)
  if [ -x /usr/bin/time ]; then
    timeout -k "$kill_grace" "$to" /usr/bin/time -v -o "$tm" "$@" > "$lg" 2>&1
  else
    timeout -k "$kill_grace" "$to" "$@" > "$lg" 2>&1
  fi
  rc=$?
  tns1=$(now_ns); t1=$(now)
  kill "$sp" 2>/dev/null; wait "$sp" 2>/dev/null
  ACTIVE_SAMPLER_PID=
  if [ "$gs" = 1 ]; then
    local delta_ns=$(( tns1 - tns0 ))
    [ "$delta_ns" -lt 0 ] && delta_ns=0
    GS_ACCUM_NS=$(( GS_ACCUM_NS + delta_ns ))
    if [ "$(gs_remaining)" -le 0 ] && { [ "$rc" = 124 ] || [ "$rc" = 137 ]; }; then
      GS_STOPLOSS_HIT=1
    fi
  fi
  dur_s=$(awk -v a="$tns0" -v b="$tns1" 'BEGIN{d=(b-a)/1000000000.0; if (d<0) d=0; printf "%.6f", d}')
  pi1=$(vm pswpin); po1=$(vm pswpout); z1=$(zram_stat); oom1=$(oom_count); tmax1=$(temp_max)
  [ "$rc" = 124 ] || [ "$rc" = 137 ] && { status=timeout; note="${note:+$note; }killed by per-item timeout"; }
  [ "$rc" != 0 ] && [ "$status" = ok ] && status=failed
  local rss fps json minavail demo_ok demo_exit demo_frames
  rss=$(awk -F: '/Maximum resident set size/{gsub(/ /,"",$2); print $2}' "$tm" 2>/dev/null)
  IFS=$'\t' read -r demo_ok fps demo_exit demo_frames json < <(parse_demo_json "$lg")
  [ "${fps:-null}" = "null" ] && fps=""
  [ "${demo_exit:-null}" = "null" ] && demo_exit=""
  [ "${demo_frames:-null}" = "null" ] && demo_frames=""
  [ "${json:-null}" = "null" ] && json=""
  if [ -n "$inner_status_file" ]; then
    local inner_rc="" inner_err=0
    [ -r "$inner_status_file" ] && inner_rc=$(sed -n 's/^rc=//p' "$inner_status_file" | head -n1)
    if [ -n "$inner_log_file" ] && [ -r "$inner_log_file" ] && grep -qiE 'VK_ERROR_|Segmentation fault|Aborted|Assertion .* failed' "$inner_log_file"; then
      inner_err=1
    fi
    if [ "$inner_rc" != "0" ] || [ "$inner_err" = 1 ]; then
      FRAMES=""
      fps=""
      [ "$status" = ok ] && status=failed
      if [ "$inner_rc" != "0" ]; then
        note="${note:+$note; }gamescope inner app failed (rc=${inner_rc:-missing})"
      else
        note="${note:+$note; }gamescope inner app logged fatal error"
      fi
    fi
  fi
  if [ "$expect_demo" = 1 ]; then
    if [ "$rc" = 0 ] && [ "$demo_ok" = 1 ]; then
      LAST_DEMO_OK=1
    else
      LAST_DEMO_OK=0
      if [ "$status" = ok ]; then
        status=failed
        if [ -z "$json" ]; then
          note="${note:+$note; }missing demo JSON result"
        else
          note="${note:+$note; }demo JSON failed (exit=${demo_exit:-missing}, frames=${demo_frames:-missing})"
        fi
      fi
    fi
  fi
  if [ -z "$rss" ]; then rss=$(cut -d, -f5 "$csv" 2>/dev/null | grep -E '^[0-9]+$' | sort -n | tail -n1); [ -n "$rss" ] && note="${note:+$note; }peak_rss_kb is the sampled (1 s) largest single-process RSS system-wide"; fi
  minavail=$(cut -d, -f2 "$csv" 2>/dev/null | grep -E '^[0-9]+$' | sort -n | head -n1)
  if [ -z "$fps" ] && [ -n "${FRAMES:-}" ] && [ "$rc" = 0 ] && [ "$status" = ok ]; then
    fps=$(awk -v f="$FRAMES" -v d="$dur_s" 'BEGIN{if (d>0) printf "%.2f", f/d}')
    [ -n "$fps" ] && note="${note:+$note; }fps=frames/wall (includes startup)"
  fi
  [ "$oom1" -gt "$oom0" ] 2>/dev/null && { note="${note:+$note; }kernel OOM events during item"; status=oom; }
  # extra per-item metrics hook (set by caller): EXTRA_JSON='"k":v'
  printf '{"name":"%s","status":"%s","exit_code":%s,"duration_s":%.3f,"timeout_s":%s,"fps":%s,"peak_rss_kb":%s,"min_mem_available_kb":%s,"swap_in_pages":%s,"swap_out_pages":%s,"zram_orig_delta_bytes":%s,"zram_used_delta_bytes":%s,"oom_events":%s,"temp_max_mC_before":%s,"temp_max_mC_after":%s,"log":"%s","note":"%s"%s%s}\n' \
    "$name" "$status" "$rc" "$dur_s" "$to" "${fps:-null}" "${rss:-null}" "${minavail:-null}" \
    "$(( ${pi1:-0} - ${pi0:-0} ))" "$(( ${po1:-0} - ${po0:-0} ))" \
    "$(( $(echo "$z1" | cut -d' ' -f1) - $(echo "$z0" | cut -d' ' -f1) ))" "$(( $(echo "$z1" | cut -d' ' -f3) - $(echo "$z0" | cut -d' ' -f3) ))" \
    "$(( ${oom1:-0} - ${oom0:-0} ))" "${tmax0:-0}" "${tmax1:-0}" "$(jstr "$lg")" "$(jstr "$note")" \
    "${json:+,\"result\":$json}" "${EXTRA_JSON:+,$EXTRA_JSON}" >> "$RESULTS"
  log "[$name] $status rc=$rc dur=$(printf '%.3f' "$dur_s")s fps=${fps:-n/a} peak_rss_kb=${rss:-n/a}"
  return "$rc"
}

# ------------------------------------------------------------------ preflight
HOSTINFO="\"kernel\":\"$(jstr "$(uname -r)")\",\"machine\":\"$(uname -m)\",\"mem_total_kb\":$(mem_kb MemTotal),\"date\":\"$(date -Is)\""
FREE_KIB=$(df -Pk / | awk 'NR==2{print $4}')
FREE_GIB=$(awk -v k="${FREE_KIB:-0}" 'BEGIN{printf "%.2f", k/1048576}')
MIN_FREE_KIB=$((MIN_FREE_GIB * 1048576))
log "== Stage 3 translation bench; OUT=$OUT; free(/)=${FREE_GIB} GiB; items=$ITEMS; gs_backend=$GS_BACKEND"
if [ "${FREE_KIB:-0}" -lt "$MIN_FREE_KIB" ]; then
  log "FATAL: df -Pk / free ${FREE_GIB} GiB (${FREE_KIB:-0} KiB) < ${MIN_FREE_GIB} GiB, refusing to start"
  printf '{"stage":3,"status":"aborted","reason":"free space on / below %s GiB","free_gib":%s,"free_kib":%s,%s}\n' "$MIN_FREE_GIB" "$FREE_GIB" "${FREE_KIB:-0}" "$HOSTINFO" > "$OUT/stage3_results.json"
  exit 2
fi
dmesg > "$OUT/dmesg_before.txt" 2>&1
VM0_IN=$(vm pswpin); VM0_OUT=$(vm pswpout); OOM_BEFORE=$(oom_count); ZR0=$(zram_stat)
{ echo "--- zramctl"; zramctl 2>&1; echo "--- swapon"; swapon --show 2>&1; echo "--- free"; free -m; echo "--- df"; df -h /; } > "$OUT/sysinfo_before.txt" 2>&1
RUN_START=$(now)

# Mesa/PanVK environment (mesa-gamestack provides it)
  if [ -r "$MESA_ENV" ]; then
  set +u
  # shellcheck source=/dev/null
  . "$MESA_ENV" on
  set -u
  log "mesa env on: $MESA_ENV"
else
  log "WARN: $MESA_ENV not found; relying on system Vulkan ICDs"
fi
export PATH="$MGS3/bin:$MGSX86:$PATH"
export LD_LIBRARY_PATH="${LD_LIBRARY_PATH:+$LD_LIBRARY_PATH:}$MGS3/lib/aarch64-linux-gnu:$MGS3/lib"
export BOX64_LD_LIBRARY_PATH="$MGS3/lib/box64-x86_64-linux-gnu${BOX64_LD_LIBRARY_PATH:+:$BOX64_LD_LIBRARY_PATH}"
export VK_ADD_IMPLICIT_LAYER_PATH="$MGS3/share/vulkan/implicit_layer.d${VK_ADD_IMPLICIT_LAYER_PATH:+:$VK_ADD_IMPLICIT_LAYER_PATH}"
export XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}
if [ ! -d "$XDG_RUNTIME_DIR" ]; then
  install -d -m 700 "$XDG_RUNTIME_DIR" || exit 2
fi

# ------------------------------------------------------------------ Wayland compositor (Gamescope runs nested in it)
ensure_compositor() {
  local s
  if [ -n "${WAYLAND_DISPLAY:-}" ] && [ -S "$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY" ]; then log "compositor: existing $WAYLAND_DISPLAY"; return 0; fi
  for s in "$XDG_RUNTIME_DIR"/wayland-[0-9]* /run/user/*/wayland-[0-9]*; do
    [ -S "$s" ] && { XDG_RUNTIME_DIR=$(dirname "$s"); WAYLAND_DISPLAY=$(basename "$s"); export XDG_RUNTIME_DIR WAYLAND_DISPLAY; log "compositor: found $s"; return 0; }
  done
  if command -v weston >/dev/null 2>&1; then
    log "compositor: starting weston (drm backend) socket=mgs-wl"
    weston --socket=mgs-wl --idle-time=0 > "$OUT/logs/weston.log" 2>&1 &
    ACTIVE_COMP_PID=$!
  elif command -v cage >/dev/null 2>&1; then
    log "compositor: starting cage socket=mgs-wl"
    WLR_BACKENDS=drm,libinput cage -- sleep 86400 > "$OUT/logs/cage.log" 2>&1 &
    ACTIVE_COMP_PID=$!
  else
    log "WARN: no Wayland compositor found (weston/cage missing); Gamescope items will fail"; return 1
  fi
  for _ in $(seq 1 30); do
    for s in "$XDG_RUNTIME_DIR"/mgs-wl "$XDG_RUNTIME_DIR"/wayland-[0-9]*; do
      [ -S "$s" ] && { WAYLAND_DISPLAY=$(basename "$s"); export WAYLAND_DISPLAY; log "compositor ready: $WAYLAND_DISPLAY"; return 0; }
    done
    sleep 1
  done
  log "WARN: compositor did not come up"; return 1
}
need_comp=0
if [ "$GS_BACKEND" != headless ]; then
  for i in gamescope_native box64_d3d9 box64_d3d11 fex_d3d9 fex_d3d11 box64_d3d12 fex_d3d12; do want "$i" && need_comp=1; done
fi
[ "$need_comp" = 1 ] && ensure_compositor

# ------------------------------------------------------------------ x86-64 RootFS (EROFS, read only loop mount)
ROOTFS_OK=0
mount_rootfs() {
  local want_img fstype opts src back_file
  [ -r "$ROOTFS_IMG" ] || { log "FATAL: RootFS image $ROOTFS_IMG missing"; exit 2; }
  want_img=$(realpath "$ROOTFS_IMG") || { log "FATAL: cannot resolve $ROOTFS_IMG"; exit 2; }
  if mountpoint -q "$ROOTFS_MNT"; then
    fstype=$(findmnt -n -o FSTYPE -M "$ROOTFS_MNT" 2>/dev/null || true)
    opts=$(findmnt -n -o OPTIONS -M "$ROOTFS_MNT" 2>/dev/null || true)
    src=$(findmnt -n -o SOURCE -M "$ROOTFS_MNT" 2>/dev/null || true)
    back_file=""
    if [ -n "$src" ]; then
      back_file=$(losetup -O BACK-FILE -n "$src" 2>/dev/null | head -n1 || true)
      [ -n "$back_file" ] && back_file=$(realpath "$back_file" 2>/dev/null || echo "$back_file")
    fi
    if [ "$fstype" != "erofs" ] || ! printf ',%s,' "$opts" | grep -q ',ro,' || [ "$back_file" != "$want_img" ]; then
      log "FATAL: $ROOTFS_MNT already mounted with mismatched source (fstype=$fstype opts=$opts back_file=${back_file:-unknown} expected=$want_img)"
      exit 2
    fi
    ROOTFS_OK=1
    log "reusing verified read-only erofs mount $want_img -> $ROOTFS_MNT"
    return 0
  fi
  mkdir -p "$ROOTFS_MNT"
  if mount -t erofs -o ro,loop "$want_img" "$ROOTFS_MNT" 2>> "$RUNLOG"; then
    ROOTFS_OK=1
    OWNED_EROFS_MOUNT=1
    log "mounted $want_img -> $ROOTFS_MNT"
    return 0
  fi
  log "FATAL: erofs mount failed (kernel needs CONFIG_EROFS_FS + loop)"
  exit 2
}
case ",$ITEMS," in *prefix_*|*box64_*|*fex_*) mount_rootfs;; esac

# FEX: RootFS + Vulkan/Wayland thunks via a private config dir (does not touch ~/.fex-emu)
FEXCONF=$OUT/fexconf; mkdir -p "$FEXCONF"
HOSTTHUNKS=$(ls -d "$MGS3"/lib/*/fex-emu/HostThunks "$MGS3"/lib/fex-emu/HostThunks 2>/dev/null | head -n1)
cat > "$FEXCONF/Config.json" <<EOF
{"Config":{"RootFS":"$ROOTFS_MNT","ThunkHostLibs":"${HOSTTHUNKS:-$MGS3/lib/aarch64-linux-gnu/fex-emu/HostThunks}","ThunkGuestLibs":"$MGS3/share/fex-emu/GuestThunks"},"ThunksDB":{"Vulkan":1,"WaylandClient":1}}
EOF
export FEX_APP_CONFIG_LOCATION="$FEXCONF/"

demo_env() { # <runner>
  export MGS_X86_ROOT=$MGSX86 MGS_ROOTFS_MNT=$ROOTFS_MNT WINEPREFIX_MGS="$PREFIX_DIR/prefix-$1"
  export BOX64_NOBANNER=1 BOX64_LOG=0
}

# ------------------------------------------------------------------ items
gs_cmd() { # [backend]: Gamescope nested on compositor or headless, 720p -> 1080p FSR. NEVER the DRM backend.
  local b=${1:-$GS_BACKEND}
  [ "$b" = auto ] && b=wayland
  GS_BIN=${GS_BIN:-$MGS3/bin/gamescope}
  echo "$GS_BIN --backend $b -w 1280 -h 720 -W 1920 -H 1080 -F fsr --"
}

demo_needs_retry() {
  local rc=$1 lg=$2
  [ "$rc" != 0 ] && return 0
  if command -v python3 >/dev/null 2>&1; then
    python3 - "$lg" <<'PY'
import json, re, sys
txt = open(sys.argv[1], errors="replace").read()
objs = re.findall(r'^\{.*\}$', txt, flags=re.M)
for s in reversed(objs):
    try:
        d = json.loads(s)
    except Exception:
        continue
    if "exit" in d or "frames" in d:
        ok = (d.get("exit") == 0 and (d.get("frames") or 0) > 0)
        sys.exit(0 if not ok else 1)
sys.exit(0)
PY
    return $?
  fi
  ! grep -q '"exit":0' "$lg" 2>/dev/null
}

write_gs_inner_wrap() {
  local wrap=$1 st=$2 ilog=$3 app_cmd=$4
  rm -f "$st" "$ilog"
  cat > "$wrap" <<EOF
#!/usr/bin/env bash
set -uo pipefail
($app_cmd) > "$ilog" 2>&1
rc=\$?
cat "$ilog"
printf 'rc=%d\n' "\$rc" > "$st"
exit "\$rc"
EOF
  chmod +x "$wrap"
}

item_gamescope_native() {
  local b=$GS_BACKEND
  [ "$b" = auto ] && b=wayland
  local wsi=wayland
  [ "$b" = headless ] && wsi=xcb
  local app=${GS_APP:-}
  if [ -z "$app" ]; then
    if   [ -x /opt/mgs-stage1/bin/vkcube ]; then app="/opt/mgs-stage1/bin/vkcube --wsi $wsi --c $((SECS * 60))"
    elif command -v vkcube >/dev/null 2>&1; then app="vkcube --wsi $wsi --c $((SECS * 60))"
    elif command -v glmark2-es2-wayland >/dev/null 2>&1; then app="glmark2-es2-wayland --fullscreen -b build:duration=$SECS"
    else log "[gamescope_native] no native Vulkan/GL test app (vkcube/glmark2) found"; printf '{"name":"gamescope_native","status":"skipped","note":"no native test app (install stage1 tools or vkcube)","exit_code":null,"duration_s":0}\n' >> "$RESULTS"; return; fi
  fi
  local wrap="$OUT/logs/gamescope_native_inner.sh"
  INNER_STATUS_FILE="$OUT/logs/gamescope_native.inner.status"
  INNER_LOG_FILE="$OUT/logs/gamescope_native.inner.log"
  write_gs_inner_wrap "$wrap" "$INNER_STATUS_FILE" "$INNER_LOG_FILE" "$app"
  EXTRA_JSON='"gamescope_backend":"'"$b"'","cmd":"gamescope --backend '"$b"' -w 1280 -h 720 -W 1920 -H 1080 -F fsr -- '"$(jstr "$app")"'"'
  case "$app" in *--c\ *) FRAMES=$(echo "$app" | sed -n 's/.*--c \([0-9]*\).*/\1/p');; *) FRAMES=;; esac
  local rc
  # shellcheck disable=SC2046
  run_item gamescope_native $((SECS + 240)) 1 $(gs_cmd "$b") "$wrap"; rc=$?
  if [ "$GS_BACKEND" = auto ] && [ "$rc" != 0 ] && grep -q "Couldn't create Wayland input objects" "$LAST_LOG" 2>/dev/null; then
    log "[gamescope_native] wayland input unavailable; falling back to headless backend"
    local happ="$app"
    case "$app" in *--wsi\ wayland*) happ="${app/--wsi wayland/--wsi xcb}";; esac
    local hwrap="$OUT/logs/gamescope_native_headless_inner.sh"
    INNER_STATUS_FILE="$OUT/logs/gamescope_native_headless.inner.status"
    INNER_LOG_FILE="$OUT/logs/gamescope_native_headless.inner.log"
    write_gs_inner_wrap "$hwrap" "$INNER_STATUS_FILE" "$INNER_LOG_FILE" "$happ"
    case "$happ" in *--c\ *) FRAMES=$(echo "$happ" | sed -n 's/.*--c \([0-9]*\).*/\1/p');; *) FRAMES=;; esac
    EXTRA_JSON='"gamescope_backend":"headless","fallback_from":"wayland","cmd":"gamescope --backend headless -w 1280 -h 720 -W 1920 -H 1080 -F fsr -- '"$(jstr "$happ")"'"'
    # shellcheck disable=SC2046
    run_item gamescope_native_headless $((SECS + 240)) 1 $(gs_cmd headless) "$hwrap"
  fi
  INNER_STATUS_FILE=; INNER_LOG_FILE=; EXTRA_JSON=; FRAMES=
}

item_prefix() { # <runner>
  local r=$1
  [ "$ROOTFS_OK" = 1 ] || log "[prefix_$r] WARN rootfs not mounted"
  demo_env "$r"
  run_item "prefix_$r" 1200 0 "$MGSX86/setup_prefix.sh" --runner "$r" "$PREFIX_DIR/prefix-$r"
}

item_demo() { # <runner> <d3d9|d3d11>
  local r=$1 api=$2 name=${1}_$2 rc b=$GS_BACKEND
  [ "$b" = auto ] && b=wayland
  demo_env "$r"
  command -v "$([ "$r" = fex ] && echo FEXInterpreter || echo box64)" >/dev/null 2>&1 || { log "[$name] emulator missing"; printf '{"name":"%s","status":"skipped","note":"emulator binary not in PATH","exit_code":null,"duration_s":0}\n' "$name" >> "$RESULTS"; return; }
  EXTRA_JSON='"mode":"gamescope+x11","gamescope_backend":"'"$b"'","runner":"'"$r"'","api":"'"$api"'","demo_seconds":'"$SECS"
  EXPECT_DEMO=1
  # shellcheck disable=SC2046
  run_item "$name" $((SECS + 420)) 1 $(gs_cmd "$b") "$MGSX86/run_demo.sh" --runner "$r" --driver x11 "$api" "$SECS"; rc=$?
  if [ "$GS_BACKEND" = auto ] && [ "$LAST_DEMO_OK" != 1 ] && grep -q "Couldn't create Wayland input objects" "$LAST_LOG" 2>/dev/null; then
    EXTRA_JSON='"mode":"gamescope+x11","gamescope_backend":"headless","fallback_from":"wayland","runner":"'"$r"'","api":"'"$api"'","demo_seconds":'"$SECS"
    # shellcheck disable=SC2046
    run_item "${name}_headless" $((SECS + 420)) 1 $(gs_cmd headless) "$MGSX86/run_demo.sh" --runner "$r" --driver x11 "$api" "$SECS"
  fi
  if [ "$LAST_DEMO_OK" != 1 ]; then
    # attempt 2/3: Wine's native Wayland driver straight on the compositor (no Gamescope)
    ensure_compositor || true
    EXTRA_JSON='"mode":"direct-wayland","runner":"'"$r"'","api":"'"$api"'","demo_seconds":'"$SECS"',"retry_of":"'"$name"'"'
    run_item "${name}_direct" $((SECS + 420)) 0 "$MGSX86/run_demo.sh" --runner "$r" --driver wayland "$api" "$SECS"
  fi
  EXPECT_DEMO=0
  EXTRA_JSON=
}

item_vkext() {
  local probe=$MGSX86/vkd3d_vk_ext_probe.sh
  [ -x "$probe" ] || probe=$MGS3/bin/vkd3d_vk_ext_probe.sh
  [ -x "$probe" ] || { printf '{"name":"vkext_probe","status":"skipped","note":"vkd3d_vk_ext_probe.sh missing","exit_code":null,"duration_s":0}\n' >> "$RESULTS"; return; }
  run_item vkext_probe 120 0 "$probe"
  if [ -r "$LAST_LOG" ] && grep -q '"vkd3d_proton_version"' "$LAST_LOG"; then
    cp "$LAST_LOG" "$OUT/vkd3d_ext_probe.json"
  fi
}

item_d3d12() { # <runner>
  local r=$1 name=${1}_d3d12 b=$GS_BACKEND
  [ "$b" = auto ] && b=wayland
  demo_env "$r"
  command -v "$([ "$r" = fex ] && echo FEXInterpreter || echo box64)" >/dev/null 2>&1 || { printf '{"name":"%s","status":"skipped","note":"emulator binary not in PATH","exit_code":null,"duration_s":0}\n' "$name" >> "$RESULTS"; return; }
  EXTRA_JSON='"mode":"gamescope+x11","gamescope_backend":"'"$b"'","runner":"'"$r"'","api":"d3d12","demo_seconds":'"$((SECS / 2 + 5))"
  EXPECT_DEMO=1
  # shellcheck disable=SC2046
  local rc
  run_item "$name" $((SECS + 420)) 1 $(gs_cmd "$b") "$MGSX86/run_demo.sh" --runner "$r" --driver x11 d3d12 "$((SECS / 2 + 5))"; rc=$?
  if [ "$GS_BACKEND" = auto ] && [ "$LAST_DEMO_OK" != 1 ] && grep -q "Couldn't create Wayland input objects" "$LAST_LOG" 2>/dev/null; then
    EXTRA_JSON='"mode":"gamescope+x11","gamescope_backend":"headless","fallback_from":"wayland","runner":"'"$r"'","api":"d3d12","demo_seconds":'"$((SECS / 2 + 5))"
    # shellcheck disable=SC2046
    run_item "${name}_headless" $((SECS + 420)) 1 $(gs_cmd headless) "$MGSX86/run_demo.sh" --runner "$r" --driver x11 d3d12 "$((SECS / 2 + 5))"
  fi
  EXPECT_DEMO=0
  EXTRA_JSON=
}

want gamescope_native && item_gamescope_native
want prefix_box64 && item_prefix box64
want prefix_fex   && item_prefix fex
want box64_d3d9   && item_demo box64 d3d9
want box64_d3d11  && item_demo box64 d3d11
want fex_d3d9     && item_demo fex d3d9
want fex_d3d11    && item_demo fex d3d11
want vkext_probe  && item_vkext
want box64_d3d12  && item_d3d12 box64
want fex_d3d12    && item_d3d12 fex

# ------------------------------------------------------------------ teardown + summary
cleanup_owned
dmesg > "$OUT/dmesg_after.txt" 2>&1
diff <(cat "$OUT/dmesg_before.txt") <(cat "$OUT/dmesg_after.txt") | grep -iE 'out of memory|oom|Killed process|segfault|panthor|mali|Call trace' > "$OUT/dmesg_new_interesting.txt" 2>/dev/null
{ echo "--- zramctl"; zramctl 2>&1; echo "--- swapon"; swapon --show 2>&1; echo "--- free"; free -m; echo "--- df"; df -h /; } > "$OUT/sysinfo_after.txt" 2>&1
VM1_IN=$(vm pswpin); VM1_OUT=$(vm pswpout); OOM_AFTER=$(oom_count); ZR1=$(zram_stat)
RUN_END=$(now)
GS_USED=$(( (GS_ACCUM_NS + 500000000) / 1000000000 ))
if [ "$(gs_remaining)" -le 0 ]; then GS_STOPLOSS_HIT=1; fi
{
  printf '{"stage":3,"status":"completed",%s,"seconds_param":%s,"run_seconds":%s,"mem_sample_interval_s":1,' "$HOSTINFO" "$SECS" "$((RUN_END - RUN_START))"
  printf '"free_gib_start":%s,"gamescope_total_budget_s":%s,"gamescope_wall_s_upper_bound":%s,"gamescope_stoploss_hit":%s,' \
    "${FREE_GIB:-0}" "$GS_TOTAL" "$GS_USED" "$([ "$GS_STOPLOSS_HIT" = 1 ] && echo true || echo false)"
  printf '"swap":{"pswpin_pages":%s,"pswpout_pages":%s},"zram_bytes":{"orig_before":%s,"orig_after":%s,"used_before":%s,"used_after":%s},"oom_events":%s,' \
    "$(( ${VM1_IN:-0} - ${VM0_IN:-0} ))" "$(( ${VM1_OUT:-0} - ${VM0_OUT:-0} ))" \
    "$(echo "$ZR0" | cut -d' ' -f1)" "$(echo "$ZR1" | cut -d' ' -f1)" "$(echo "$ZR0" | cut -d' ' -f3)" "$(echo "$ZR1" | cut -d' ' -f3)" "$(( ${OOM_AFTER:-0} - ${OOM_BEFORE:-0} ))"
  printf '"rootfs":{"image":"%s","mount":"%s","mounted":%s},"items":[' "$(jstr "$ROOTFS_IMG")" "$(jstr "$ROOTFS_MNT")" "$([ "$ROOTFS_OK" = 1 ] && echo true || echo false)"
  paste -sd, "$RESULTS"
  printf ']}\n'
} > "$OUT/stage3_results.json"
if command -v python3 >/dev/null 2>&1; then
  if python3 -m json.tool "$OUT/stage3_results.json" > "$OUT/stage3_results.pretty.json"; then
    mv "$OUT/stage3_results.pretty.json" "$OUT/stage3_results.json"
  else
    rm -f "$OUT/stage3_results.pretty.json"
    log "ERROR: $OUT/stage3_results.json failed JSON validation"
    exit 1
  fi
fi
log "== done; results: $OUT/stage3_results.json"
exit 0
