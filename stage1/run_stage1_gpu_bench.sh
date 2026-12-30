#!/usr/bin/env bash
# run_stage1_gpu_bench.sh - Stage 1 same-conditions GPU benchmark (board side, Debian trixie arm64).
#
# Compares, on one RK3588 (Mali-G610) board:
#   (a) Panfrost native GL  vs  Zink-over-PanVK    (glmark2-es2-wayland / glmark2-wayland)
#   (b) PanVK native Vulkan                         (vkmark --winsys wayland)
#   (c) queue submit latency                        (vk_submit_latency)
#   (d) AFBC on / off                               (PAN_MESA_DEBUG=noafbc, PANVK_DEBUG=noafbc)
#   (e) background 1 Hz CSV sampling of GPU devfreq and every thermal zone
#   (f) structured results.json + raw log directory
#
# Needs a running Wayland compositor (weston/cage) provided by the caller:
#   WAYLAND_DISPLAY (and XDG_RUNTIME_DIR) must be exported.  Without them the
#   Wayland items are recorded as "skipped"; vk_submit_latency still runs.
# Only bash + coreutils/awk/sed/grep (+ optional /usr/bin/time, timeout, dmesg) are used.
#
# Exit code: 0 = script ran to the end (look at results.json for per-item status),
#            2 = usage error, 3 = pre-flight failure (disk space).

set -o pipefail

SCRIPT_VERSION="1.0"
OUTDIR=""
DURATION=10                 # seconds per benchmark scene (glmark2 / vkmark)
TOOLS_PREFIX="/opt/mgs-stage1"
MESA_ENV="/opt/mesa-main/mesa-env.sh"
SIZE="1280x720"
COOLDOWN=5                  # seconds between items
MAX_TEMP_C=95               # wait for cool-down before starting an item above this
ITEMS="info,latency,vkmark,glmark2"
MIN_FREE_GIB=5
LAT_ITERATIONS=2000
LAT_WARMUP=200
SKIP_DF_CHECK=0
SYSFS=${SYSFS:-/sys}     # overridable for tests

usage() {
    cat <<EOF
usage: $0 --outdir DIR [options]
  --outdir DIR        output directory (created; must not contain a previous run)
  --duration SEC      seconds per scene for glmark2/vkmark (default $DURATION)
  --size WxH          benchmark surface size (default $SIZE)
  --tools-prefix DIR  stage1 tools prefix (default $TOOLS_PREFIX)
  --mesa-env FILE     Mesa environment script (default $MESA_ENV), sourced as: source FILE on
  --items LIST        comma list of: info,latency,vkmark,glmark2 (default $ITEMS)
  --cooldown SEC      pause between items (default $COOLDOWN)
  --max-temp C        delay an item while any thermal zone is above C degC (default $MAX_TEMP_C)
  --iterations N      vk_submit_latency samples (default $LAT_ITERATIONS)
  --skip-df-check     do not enforce >= ${MIN_FREE_GIB} GiB free on /
  -h, --help
environment: WAYLAND_DISPLAY, XDG_RUNTIME_DIR provided by the caller.
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --outdir) OUTDIR=${2:?}; shift 2 ;;
        --duration) DURATION=${2:?}; shift 2 ;;
        --size) SIZE=${2:?}; shift 2 ;;
        --tools-prefix) TOOLS_PREFIX=${2:?}; shift 2 ;;
        --mesa-env) MESA_ENV=${2:?}; shift 2 ;;
        --items) ITEMS=${2:?}; shift 2 ;;
        --cooldown) COOLDOWN=${2:?}; shift 2 ;;
        --max-temp) MAX_TEMP_C=${2:?}; shift 2 ;;
        --iterations) LAT_ITERATIONS=${2:?}; shift 2 ;;
        --skip-df-check) SKIP_DF_CHECK=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
done
[ -n "$OUTDIR" ] || { usage >&2; exit 2; }
case "$DURATION$COOLDOWN$MAX_TEMP_C$LAT_ITERATIONS" in
    *[!0-9]*) echo "numeric option expected" >&2; exit 2 ;;
esac
[[ "$SIZE" =~ ^[1-9][0-9]*x[1-9][0-9]*$ ]] || { echo "--size must be WxH (positive integers)" >&2; exit 2; }
[ -n "$ITEMS" ] || { echo "--items must not be empty" >&2; exit 2; }
IFS=',' read -r -a _stage1_items <<< "$ITEMS"
for _it in "${_stage1_items[@]}"; do
    case "$_it" in
        info|latency|vkmark|glmark2) ;;
        *) echo "unknown --items entry: '${_it}' (allowed: info,latency,vkmark,glmark2)" >&2; exit 2 ;;
    esac
done

# ---------------------------------------------------------------- helpers
now_s() { date +%s.%N; }
vm_get() { awk -v k="$1" '$1==k{print $2; found=1} END{if(!found)print 0}' /proc/vmstat; }

# json string escape: safely handles single-line and multi-line strings, quotes, backslashes and control chars
jstr() {
    if has python3; then
        python3 -c 'import json,sys; print(json.dumps(sys.argv[1]), end="")' "$1"
    else
        local s
        s=$(printf '%s' "$1" | tr -d '\000-\010\013\014\016-\037' |
            awk 'BEGIN{ORS=""} {gsub(/\\/,"\\\\"); gsub(/"/,"\\\""); gsub(/\t/,"\\t"); if(NR>1) printf "\\n"; printf "%s",$0}')
        printf '"%s"' "$s"
    fi
}

has() { command -v "$1" >/dev/null 2>&1; }

want_item() { case ",$ITEMS," in *",$1,"*) return 0 ;; *) return 1 ;; esac; }

# ---------------------------------------------------------------- pre-flight
if [ -e "$OUTDIR" ]; then
    for marker in results.json items.ndjson sensors.csv run.log .phase; do
        if [ -e "$OUTDIR/$marker" ]; then
            echo "FATAL: output directory $OUTDIR already contains previous run artifact ($marker); refusing to overwrite" >&2
            exit 2
        fi
    done
fi
mkdir -p "$OUTDIR/logs" || { echo "cannot create $OUTDIR" >&2; exit 2; }
OUTDIR=$(cd "$OUTDIR" && pwd)
LOGDIR="$OUTDIR/logs"
ITEMS_ND="$OUTDIR/items.ndjson"
: > "$ITEMS_ND"

FREE_KIB=$(df -Pk / | awk 'NR==2{print $4}')
FREE_GIB=$(awk -v k="$FREE_KIB" 'BEGIN{printf "%.2f", k/1048576}')
df -h / > "$LOGDIR/df_root.txt" 2>&1
if [ "$SKIP_DF_CHECK" -eq 0 ] && [ "${FREE_KIB:-0}" -lt $((MIN_FREE_GIB * 1048576)) ]; then
    echo "FATAL: only ${FREE_GIB} GiB free on / (need >= ${MIN_FREE_GIB} GiB)" >&2
    printf '{"script":"run_stage1_gpu_bench.sh","ok":false,"error":"insufficient disk space","free_gib":%s}\n' "$FREE_GIB" > "$OUTDIR/results.json"
    exit 3
fi

# Mesa environment (provided by the stack builder). A missing file is recorded, not fatal.
MESA_ENV_STATE="absent"
if [ -r "$MESA_ENV" ]; then
    # shellcheck disable=SC1090
    if . "$MESA_ENV" on > "$LOGDIR/mesa_env_source.log" 2>&1; then MESA_ENV_STATE="on"; else MESA_ENV_STATE="source-failed"; fi
else
    echo "WARN: $MESA_ENV not readable; using whatever Mesa the system provides" >&2
fi
MESA_PREFIX=${MESA_PREFIX:-/opt/mesa-main}
PANVK_ICD=${PANVK_ICD:-$MESA_PREFIX/share/vulkan/icd.d/panfrost_icd.aarch64.json}
[ -r "$PANVK_ICD" ] || echo "WARN: PanVK ICD json $PANVK_ICD not found" >&2

export PATH="$TOOLS_PREFIX/bin:$PATH"
# stage1 private libs go last so they never shadow Mesa / system libraries
export LD_LIBRARY_PATH="${LD_LIBRARY_PATH:+$LD_LIBRARY_PATH:}$TOOLS_PREFIX/lib:$TOOLS_PREFIX/lib/aarch64-linux-gnu"

WAYLAND_OK=0
if [ -n "${WAYLAND_DISPLAY:-}" ]; then
    wsock="$WAYLAND_DISPLAY"
    case "$wsock" in /*) ;; *) wsock="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/$wsock" ;; esac
    if [ -S "$wsock" ]; then WAYLAND_OK=1; else echo "WARN: Wayland socket $wsock missing; Wayland items will be skipped" >&2; fi
else
    echo "WARN: WAYLAND_DISPLAY not set; Wayland items will be skipped" >&2
fi

# ---------------------------------------------------------------- sensors
# shellcheck disable=SC2012
GPU_DEVFREQ=$(ls -d "$SYSFS"/class/devfreq/*gpu* 2>/dev/null | sort)
# shellcheck disable=SC2012
TZ_LIST=$(ls -d "$SYSFS"/class/thermal/thermal_zone* 2>/dev/null | sort -V)
CSV="$OUTDIR/sensors.csv"
PHASE_FILE="$OUTDIR/.phase"
echo "idle" > "$PHASE_FILE"

sensor_header() {
    printf 'epoch,phase'
    local d z n=0
    for d in $GPU_DEVFREQ; do printf ',freq_%s_hz' "$(basename "$d")"; done
    for z in $TZ_LIST; do
        printf ',temp_%s_%s_mC' "$(basename "$z" | sed 's/thermal_zone//')" "$(sed 's/[^A-Za-z0-9_-]/_/g' "$z/type" 2>/dev/null | tr -d '\n')"
        n=$((n + 1))
    done
    printf '\n'
}

sensor_loop() {
    local d z v
    while :; do
        printf '%s,%s' "$(date +%s.%N)" "$(cat "$PHASE_FILE" 2>/dev/null)"
        for d in $GPU_DEVFREQ; do v=$(cat "$d/cur_freq" 2>/dev/null); printf ',%s' "${v:-}"; done
        for z in $TZ_LIST; do v=$(cat "$z/temp" 2>/dev/null); printf ',%s' "${v:-}"; done
        printf '\n'
        sleep 1
    done
}

sensor_header > "$CSV"
sensor_loop >> "$CSV" 2>/dev/null &
SENSOR_PID=$!
cleanup() { [ -n "${SENSOR_PID:-}" ] && kill "$SENSOR_PID" 2>/dev/null; wait "$SENSOR_PID" 2>/dev/null; }
trap cleanup EXIT
trap 'exit 130' INT TERM

max_temp_c() {
    local z v m=0
    for z in $TZ_LIST; do v=$(cat "$z/temp" 2>/dev/null); [ -n "$v" ] && [ "$v" -gt "$m" ] && m=$v; done
    echo $((m / 1000))
}

# Per-phase (or all rows when ph is empty or "*") sensor summary as a JSON object, from the CSV.
sensor_summary() {
    awk -F, -v ph="$1" '
        NR==1 { for (i=1;i<=NF;i++) col[i]=$i; nf=NF; next }
        ph!="" && ph!="*" && $2!=ph { next }
        { n++
          for (i=3;i<=nf;i++) if ($i!="") {
              v=$i+0; s[i]+=v; c[i]++
              if (!(i in mx) || v>mx[i]) mx[i]=v
              if (!(i in mn) || v<mn[i]) mn[i]=v } }
        END {
          printf "{\"samples\":%d", n
          for (i=3;i<=nf;i++) if (c[i]>0) {
              if (col[i] ~ /^freq_/) printf ",\"%s\":{\"min\":%d,\"avg\":%.0f,\"max\":%d}", col[i], mn[i], s[i]/c[i], mx[i]
              else printf ",\"%s\":{\"min\":%d,\"avg\":%.0f,\"max\":%d}", col[i], mn[i], s[i]/c[i], mx[i]
          }
          printf "}" }' "$CSV"
}

# ---------------------------------------------------------------- baseline state
VM_IN0=$(vm_get pswpin); VM_OUT0=$(vm_get pswpout); OOM0=$(vm_get oom_kill)
T_START=$(now_s)
dmesg > "$LOGDIR/dmesg_before.txt" 2>&1
DMESG_OK=1; grep -q 'Operation not permitted\|not permitted' "$LOGDIR/dmesg_before.txt" && DMESG_OK=0

# ---------------------------------------------------------------- item runner
# run_item NAME TIMEOUT_S PARSER -- cmd...
#   Always returns 0 so that a failing item never stops the run.
ITEM_COUNT=0
run_item() {
    local name=$1 to=$2 parser=$3; shift 4
    local log="$LOGDIR/$name.log" tfile="$LOGDIR/$name.time" cmdstr="$*"
    local t0 t1 rc status in0 out0 in1 out1 rss="" metrics="{}" w=0
    ITEM_COUNT=$((ITEM_COUNT + 1))

    while [ "$(max_temp_c)" -ge "$MAX_TEMP_C" ] && [ "$w" -lt 180 ]; do
        echo "idle-cooldown" > "$PHASE_FILE"; sleep 5; w=$((w + 5))
    done
    local cur_t
    cur_t=$(max_temp_c)
    if [ "$cur_t" -ge "$MAX_TEMP_C" ]; then
        echo "[$(date +%T)] SKIP $name: over_temp (${cur_t}C >= ${MAX_TEMP_C}C after ${w}s cooldown)" | tee -a "$OUTDIR/run.log"
        printf '{"name":%s,"status":"skipped","reason":"over_temp","max_temp_c":%d,"limit_temp_c":%d,"_phase":"%s"}\n' \
            "$(jstr "$name")" "$cur_t" "$MAX_TEMP_C" "$name" >> "$ITEMS_ND"
        return 0
    fi
    echo "$name" > "$PHASE_FILE"
    in0=$(vm_get pswpin); out0=$(vm_get pswpout)
    echo "[$(date +%T)] >>> $name (timeout ${to}s): $cmdstr" | tee -a "$OUTDIR/run.log"

    t0=$(now_s)
    if [ -x /usr/bin/time ]; then
        /usr/bin/time -v -o "$tfile" timeout -k 5 "$to" "$@" > "$log" 2>&1 < /dev/null
        rc=$?
        rss=$(awk -F: '/Maximum resident set size/{gsub(/ /,"",$2); print $2}' "$tfile" 2>/dev/null)
    else
        timeout -k 5 "$to" "$@" > "$log" 2>&1 < /dev/null
        rc=$?
    fi
    t1=$(now_s)
    in1=$(vm_get pswpin); out1=$(vm_get pswpout)
    echo "idle" > "$PHASE_FILE"

    case $rc in 0) status=ok ;; 124|137) status=timeout ;; *) status=failed ;; esac
    metrics=$(parse_metrics "$parser" "$log")
    echo "[$(date +%T)] <<< $name rc=$rc status=$status" | tee -a "$OUTDIR/run.log"

    printf '{"name":%s,"status":"%s","exit_code":%d,"duration_s":%.2f,"timeout_s":%d,"command":%s,"log":%s,"max_rss_kib":%s,"swap_in_pages":%d,"swap_out_pages":%d,"metrics":%s,"_phase":%s}\n' \
        "$(jstr "$name")" "$status" "$rc" "$(awk -v a="$t0" -v b="$t1" 'BEGIN{print b-a}')" "$to" \
        "$(jstr "$cmdstr")" "$(jstr "logs/$name.log")" "${rss:-null}" "$((in1 - in0))" "$((out1 - out0))" \
        "$metrics" "$(jstr "$name")" >> "$ITEMS_ND"
    sleep "$COOLDOWN"
    return 0
}

skip_item() { # skip_item NAME REASON
    ITEM_COUNT=$((ITEM_COUNT + 1))
    echo "[$(date +%T)] --- $1 skipped: $2" | tee -a "$OUTDIR/run.log"
    printf '{"name":%s,"status":"skipped","exit_code":null,"reason":%s,"metrics":{},"_phase":%s}\n' \
        "$(jstr "$1")" "$(jstr "$2")" "$(jstr "$1")" >> "$ITEMS_ND"
}

# parse_metrics PARSER LOG -> JSON object string
parse_metrics() {
    local p=$1 log=$2 score renderer ver dev fps
    case "$p" in
        glmark2)
            score=$(sed -n 's/.*glmark2 Score: *\([0-9][0-9]*\).*/\1/p' "$log" | tail -1)
            renderer=$(sed -n 's/^ *GL_RENDERER: *//p' "$log" | head -1)
            ver=$(sed -n 's/^ *GL_VERSION: *//p' "$log" | head -1)
            fps=$(awk '/FPS:/ {for(i=1;i<=NF;i++) if($i=="FPS:"){s+=$(i+1);n++}} END{if(n)printf "%.1f", s/n}' "$log")
            printf '{"score":%s,"gl_renderer":%s,"gl_version":%s,"scene_fps_mean":%s}' \
                "${score:-null}" "$(jstr "$renderer")" "$(jstr "$ver")" "${fps:-null}" ;;
        vkmark)
            score=$(sed -n 's/.*vkmark Score: *\([0-9][0-9]*\).*/\1/p' "$log" | tail -1)
            dev=$(sed -n 's/^ *Device Name: *//p' "$log" | head -1)
            [ -n "$dev" ] || dev=$(sed -n 's/^ *Device: *//p' "$log" | head -1)
            fps=$(awk '/FPS:/ {for(i=1;i<=NF;i++) if($i=="FPS:"){s+=$(i+1);n++}} END{if(n)printf "%.1f", s/n}' "$log")
            printf '{"score":%s,"device":%s,"scene_fps_mean":%s}' "${score:-null}" "$(jstr "$dev")" "${fps:-null}" ;;
        json)  # tool prints a single JSON document on stdout; stderr is mixed into the log, so pick the line starting with '{'
            fps=$(grep -m1 '^{' "$log")
            if [ -n "$fps" ]; then printf '%s' "$fps"; else printf '{}'; fi ;;
        renderer)
            renderer=$(grep -m3 -i 'renderer string\|OpenGL ES profile version\|OpenGL core profile renderer' "$log" | tr '\n' ';')
            printf '{"renderer_lines":%s}' "$(jstr "$renderer")" ;;
        *) printf '{}' ;;
    esac
}

# ---------------------------------------------------------------- env variants
# Each variant is rendered as "env" arguments in the recorded command line.
ENV_NATIVE=(env -u MESA_LOADER_DRIVER_OVERRIDE -u GALLIUM_DRIVER "PAN_MESA_DEBUG=")
ENV_NATIVE_NOAFBC=(env -u MESA_LOADER_DRIVER_OVERRIDE -u GALLIUM_DRIVER "PAN_MESA_DEBUG=noafbc")
ENV_ZINK=(env "MESA_LOADER_DRIVER_OVERRIDE=zink" "VK_ICD_FILENAMES=$PANVK_ICD" "VK_DRIVER_FILES=$PANVK_ICD" "PANVK_DEBUG=")
ENV_ZINK_NOAFBC=(env "MESA_LOADER_DRIVER_OVERRIDE=zink" "VK_ICD_FILENAMES=$PANVK_ICD" "VK_DRIVER_FILES=$PANVK_ICD" "PANVK_DEBUG=noafbc")
ENV_PANVK=(env -u MESA_LOADER_DRIVER_OVERRIDE "VK_ICD_FILENAMES=$PANVK_ICD" "VK_DRIVER_FILES=$PANVK_ICD" "PANVK_DEBUG=")
ENV_PANVK_NOAFBC=(env -u MESA_LOADER_DRIVER_OVERRIDE "VK_ICD_FILENAMES=$PANVK_ICD" "VK_DRIVER_FILES=$PANVK_ICD" "PANVK_DEBUG=noafbc")

# Time budget per scene-based benchmark: scenes * duration + generous start-up / compile slack.
glmark2_scenes() { # echoes -b arguments
    local s
    for s in build texture shading bump effect2d desktop jellyfish terrain; do printf -- '-b\n%s:duration=%s\n' "$s" "$DURATION"; done
}
GLMARK_SCENES=8
vkmark_scenes() {
    local s
    for s in vertex texture shading desktop cube clear; do printf -- '-b\n%s:duration=%s\n' "$s" "$DURATION"; done
}
VKMARK_SCENES=6

GL_TIMEOUT=$((GLMARK_SCENES * DURATION + 240))
VK_TIMEOUT=$((VKMARK_SCENES * DURATION + 240))

# ---------------------------------------------------------------- run the matrix
if want_item info; then
    if has vulkaninfo; then
        run_item vulkaninfo_summary 60 none -- "${ENV_PANVK[@]}" vulkaninfo --summary
    else
        skip_item vulkaninfo_summary "vulkaninfo not installed"
    fi
    if has eglinfo && [ "$WAYLAND_OK" -eq 1 ]; then
        run_item eglinfo_native 60 renderer -- "${ENV_NATIVE[@]}" eglinfo -B
        run_item eglinfo_zink 60 renderer -- "${ENV_ZINK[@]}" eglinfo -B
    else
        skip_item eglinfo "eglinfo missing or no Wayland"
    fi
fi

if want_item latency; then
    if has vk_submit_latency; then
        run_item vk_submit_latency_icd 30 json -- "${ENV_PANVK[@]}" vk_submit_latency --icd-name
        run_item vk_submit_latency 300 json -- "${ENV_PANVK[@]}" vk_submit_latency --warmup "$LAT_WARMUP" --iterations "$LAT_ITERATIONS"
    else
        skip_item vk_submit_latency "vk_submit_latency not found in PATH ($TOOLS_PREFIX/bin)"
    fi
fi

if want_item vkmark; then
    if ! has vkmark; then skip_item vkmark "vkmark not installed"
    elif [ "$WAYLAND_OK" -ne 1 ]; then skip_item vkmark "no Wayland compositor"
    else
        mapfile -t VKS < <(vkmark_scenes)
        run_item vkmark_panvk_afbc "$VK_TIMEOUT" vkmark -- "${ENV_PANVK[@]}" vkmark --winsys wayland -s "$SIZE" "${VKS[@]}"
        run_item vkmark_panvk_noafbc "$VK_TIMEOUT" vkmark -- "${ENV_PANVK_NOAFBC[@]}" vkmark --winsys wayland -s "$SIZE" "${VKS[@]}"
    fi
fi

if want_item glmark2; then
    mapfile -t GLS < <(glmark2_scenes)
    for bin in glmark2-es2-wayland glmark2-wayland; do
        tag=${bin#glmark2-}; tag=${tag%-wayland}; [ "$tag" = "wayland" ] && tag=gl
        if ! has "$bin"; then skip_item "${bin}" "$bin not installed"; continue; fi
        if [ "$WAYLAND_OK" -ne 1 ]; then skip_item "$bin" "no Wayland compositor"; continue; fi
        run_item "glmark2_${tag}_panfrost_afbc"   "$GL_TIMEOUT" glmark2 -- "${ENV_NATIVE[@]}"       "$bin" -s "$SIZE" "${GLS[@]}"
        run_item "glmark2_${tag}_zink_afbc"       "$GL_TIMEOUT" glmark2 -- "${ENV_ZINK[@]}"         "$bin" -s "$SIZE" "${GLS[@]}"
        run_item "glmark2_${tag}_panfrost_noafbc" "$GL_TIMEOUT" glmark2 -- "${ENV_NATIVE_NOAFBC[@]}" "$bin" -s "$SIZE" "${GLS[@]}"
        run_item "glmark2_${tag}_zink_noafbc"     "$GL_TIMEOUT" glmark2 -- "${ENV_ZINK_NOAFBC[@]}"   "$bin" -s "$SIZE" "${GLS[@]}"
    done
fi

# ---------------------------------------------------------------- epilogue
echo "idle" > "$PHASE_FILE"
sleep 2
T_END=$(now_s)
VM_IN1=$(vm_get pswpin); VM_OUT1=$(vm_get pswpout); OOM1=$(vm_get oom_kill)
dmesg > "$LOGDIR/dmesg_after.txt" 2>&1
diff "$LOGDIR/dmesg_before.txt" "$LOGDIR/dmesg_after.txt" | sed -n 's/^> //p' > "$LOGDIR/dmesg_new.txt"
KEYWORDS='out of memory|oom-kill|oom_reaper|killed process|panthor|panfrost|gpu fault|mali|drm.*error|page allocation failure|segfault|soft lockup|rcu.*stall|thermal.*(critical|shutdown)'
grep -Ei "$KEYWORDS" "$LOGDIR/dmesg_new.txt" > "$LOGDIR/dmesg_keywords_new.txt" 2>/dev/null
grep -Ei "$KEYWORDS" "$LOGDIR/dmesg_after.txt" > "$LOGDIR/dmesg_keywords_all.txt" 2>/dev/null
N_NEW=$(wc -l < "$LOGDIR/dmesg_keywords_new.txt" | tr -d ' ')
N_ALL=$(wc -l < "$LOGDIR/dmesg_keywords_all.txt" | tr -d ' ')
N_OOM=$(grep -Eic 'out of memory|oom-kill|killed process' "$LOGDIR/dmesg_new.txt")
N_PANTHOR_ERR=$(grep -Ei 'panthor|panfrost' "$LOGDIR/dmesg_new.txt" | grep -Eic 'error|fault|timeout|fail|reset|stuck')

cleanup
SENSOR_PID=""

# ---------------------------------------------------------------- results.json
{
    printf '{\n'
    printf '"script":"run_stage1_gpu_bench.sh","script_version":"%s","ok":true,\n' "$SCRIPT_VERSION"
    printf '"started_epoch":%.0f,"finished_epoch":%.0f,"wall_s":%.1f,\n' "$T_START" "$T_END" "$(awk -v a="$T_START" -v b="$T_END" 'BEGIN{print b-a}')"
    printf '"args":{"outdir":%s,"duration_per_scene_s":%d,"size":%s,"tools_prefix":%s,"items":%s,"cooldown_s":%d,"max_temp_c":%d},\n' \
        "$(jstr "$OUTDIR")" "$DURATION" "$(jstr "$SIZE")" "$(jstr "$TOOLS_PREFIX")" "$(jstr "$ITEMS")" "$COOLDOWN" "$MAX_TEMP_C"
    printf '"system":{"hostname":%s,"kernel":%s,"model":%s,"mem_total_kib":%s,"free_disk_gib":%s,"mesa_env":"%s","mesa_prefix":%s,"panvk_icd":%s,"wayland_display":%s,"wayland_ok":%s,"gpu_devfreq":%s,"thermal_zones":%d},\n' \
        "$(jstr "$(hostname)")" "$(jstr "$(uname -r)")" "$(jstr "$(cat /proc/device-tree/model 2>/dev/null | tr -d '\0')")" \
        "$(awk '/MemTotal/{print $2}' /proc/meminfo)" "$FREE_GIB" "$MESA_ENV_STATE" "$(jstr "$MESA_PREFIX")" "$(jstr "$PANVK_ICD")" \
        "$(jstr "${WAYLAND_DISPLAY:-}")" "$([ "$WAYLAND_OK" -eq 1 ] && echo true || echo false)" \
        "$(jstr "$(echo "$GPU_DEVFREQ" | tr '\n' ' ')")" "$(echo "$TZ_LIST" | grep -c thermal_zone)"
    printf '"items":[\n'
    first=1
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        ph=$(printf '%s' "$line" | sed -n 's/.*"_phase":"\([^"]*\)"}$/\1/p')
        base=${line%,\"_phase\":*}
        [ "$first" -eq 1 ] || printf ',\n'
        first=0
        printf '%s,"sensors":%s}' "$base" "$(sensor_summary "$ph")"
    done < "$ITEMS_ND"
    printf '\n],\n'
    printf '"epilogue":{"dmesg_readable":%s,"dmesg_keyword_lines_new":%d,"dmesg_keyword_lines_total":%d,"oom_events_new":%d,"panthor_panfrost_error_lines_new":%d,'  \
        "$([ "$DMESG_OK" -eq 1 ] && echo true || echo false)" "$N_NEW" "$N_ALL" "$N_OOM" "$N_PANTHOR_ERR"
    printf '"vmstat":{"pswpin_delta":%d,"pswpout_delta":%d,"oom_kill_delta":%d},' "$((VM_IN1 - VM_IN0))" "$((VM_OUT1 - VM_OUT0))" "$((OOM1 - OOM0))"
    printf '"dmesg_files":["logs/dmesg_keywords_new.txt","logs/dmesg_keywords_all.txt","logs/dmesg_new.txt"]},\n'
    printf '"sensor_csv":"sensors.csv","sensor_overall":%s\n' "$(sensor_summary '*')"
    printf '}\n'
} > "$OUTDIR/results.json"

echo "done: $OUTDIR/results.json"
if has python3; then
    if python3 -m json.tool "$OUTDIR/results.json" > /dev/null 2>&1; then
        echo "results.json validated"
    else
        echo "ERROR: results.json failed JSON validation" >&2
        exit 1
    fi
fi
exit 0
