#!/usr/bin/env bash
# PPSSPPHeadless on the Vulkan backend (offscreen, no window/compositor needed). Board-side script.
#
# Usage: run_ppsspp_vulkan.sh [--pkg-dir DIR] [--outdir DIR] [--graphics vulkan|software]
#                             [--demo-seconds N]
# Output: <outdir>/ppsspp_vulkan.json (also on stdout, single line), raw logs in <outdir>/
# Exit:   0 = Vulkan smoke test passed (guardband.prx matches its reference), 1 = failed, 2 = usage/missing files.
#
# Payload (all legal, open source):
#   * pspautotests (github.com/hrydgard/pspautotests): GPU-conformance test .prx files with
#     reference output. No game ROM / BIOS is needed: PPSSPP ships its own HLE.
#   * a few small 3D PSPSDK sample homebrews that live in the pspautotests repo (demos/*.pbp).
# Every PPSSPPHeadless invocation is wrapped in `timeout 90`.
#
# Metrics: per-group pass/fail counts, wall time per group and tests/second. This is a *throughput
# and correctness* probe of the Vulkan path (Mali-G610 + PanVK/Zink), not a game-FPS number: the
# headless frontend renders 480x272 offscreen and has no per-frame timing output.
set -u

PKG_DIR=${PKG_DIR:-/opt/mgs-stage2}
OUTDIR=""
GFX=vulkan
DEMO_SEC=15
while [ $# -gt 0 ]; do
  case "$1" in
    --pkg-dir)      PKG_DIR=$2; shift 2 ;;
    --outdir)       OUTDIR=$2; shift 2 ;;
    --graphics)     GFX=$2; shift 2 ;;
    --demo-seconds) DEMO_SEC=$2; shift 2 ;;
    -h|--help)      sed -n '2,20p' "$0"; exit 0 ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done

PKG_DIR=$(cd "$PKG_DIR" && pwd) || exit 2
BIN=$(realpath "$PKG_DIR/bin/PPSSPPHeadless") || exit 2
PT=$(realpath "$PKG_DIR/data/pspautotests") || exit 2
[ -x "$BIN" ] || { echo "missing $BIN" >&2; exit 2; }
[ -d "$PT/tests" ] || { echo "missing $PT/tests" >&2; exit 2; }
OUTDIR=${OUTDIR:-$(mktemp -d /tmp/ppsspp.XXXXXX)}
mkdir -p "$OUTDIR" || exit 2
OUTDIR=$(cd "$OUTDIR" && pwd) || exit 2
export LD_LIBRARY_PATH="$PKG_DIR/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
# headless Vulkan needs no WSI, but keep a stable device choice if the loader sees several
cd "$OUTDIR" || exit 2          # PPSSPP writes __testfailure.bmp etc. into the cwd
SUMMARY="$OUTDIR/groups.tsv"; : > "$SUMMARY"

# run_group NAME TIMEOUT PATH...   (absolute paths; "dir/..." recurses over *.prx)
run_group() {
  local name=$1 tmo=$2; shift 2
  local out="$OUTDIR/$name.out" t0 t1 rc
  rm -f "$OUTDIR/$name.results.tsv"
  t0=$(date +%s.%N)
  timeout -k 5 "$tmo" "$BIN" --graphics="$GFX" --compare --root "$PT" --timeout=60 \
      --results="$OUTDIR/$name.results.tsv" "$@" > "$out" 2> "$OUTDIR/$name.err"
  rc=$?
  t1=$(date +%s.%N)
  printf '%s\t%s\t%s\t%s\n' "$name" "$rc" "$(awk -v a="$t0" -v b="$t1" 'BEGIN{printf "%.2f", b-a}')" "$out" >> "$SUMMARY"
  return $rc
}

# 1) smoke test: one GPU test that passes with the reference (software) renderer; proves Vulkan
#    instance/device/queue creation + render + readback. Status comes from the per-test result line.
run_group smoke 90 "$PT/tests/gpu/clipping/guardband.prx"
SMOKE_RC=$?
SMOKE_STATUS=$(awk -F'\t' 'NR==1{print $2}' "$OUTDIR/smoke.results.tsv" 2>/dev/null)
SMOKE_STATUS=${SMOKE_STATUS:-none}

# 2) GPU conformance groups
for g in gpu/simple gpu/primitives gpu/clipping gpu/lighting gpu/texfunc gpu/texcolors gpu/depth gpu/stencil gpu/vertices gpu/transfer gpu/rendertarget gpu/triangle; do
  [ -d "$PT/tests/$g" ] || continue
  run_group "$(echo "$g" | tr / _)" 90 "$PT/tests/$g/..."
done

# 3) 3D homebrew demos: run a fixed number of seconds, then grab the frame
: > "$OUTDIR/demos.tsv"
for d in cube celshading envmap blend; do
  f="$PT/demos/$d.pbp"; [ -f "$f" ] || continue
  rm -f "$OUTDIR/demo_$d.png"
  t0=$(date +%s.%N)
  timeout -k 5 90 "$BIN" --graphics="$GFX" --timeout="$DEMO_SEC" --screenshot-save="$OUTDIR/demo_$d.png" "$f" \
    > "$OUTDIR/demo_$d.out" 2> "$OUTDIR/demo_$d.err"
  rc=$?
  t1=$(date +%s.%N)
  png=0; [ -s "$OUTDIR/demo_$d.png" ] && png=1
  printf 'demo_%s\t%s\t%s\t%s\t%s\n' "$d" "$rc" "$(awk -v a="$t0" -v b="$t1" 'BEGIN{printf "%.2f", b-a}')" "$png" "$OUTDIR/demo_$d.out" >> "$OUTDIR/demos.tsv"
done

python3 - "$OUTDIR" "$GFX" "$SMOKE_RC" "$SMOKE_STATUS" <<'PY'
import json, os, re, sys
outdir, gfx, smoke_rc, smoke_status = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4]
PASS = re.compile(r"\b(\d+)\s*(?:/|of)\s*(\d+)\b.*(?:pass|ok)", re.I)
groups = []
for line in open(os.path.join(outdir, "groups.tsv")):
    name, rc, secs, outp = line.rstrip("\n").split("\t")
    text = open(outp, errors="replace").read()
    results = []
    rp = os.path.join(outdir, name + ".results.tsv")
    if os.path.exists(rp):
        for r in open(rp, errors="replace"):
            parts = r.rstrip("\n").split("\t")
            if len(parts) >= 2:
                results.append(parts[:3])
    ok = sum(1 for r in results if r[1] == "ok")
    failed = sum(1 for r in results if r[1] != "ok")
    groups.append({"name": name, "exit_code": int(rc), "wall_s": float(secs),
                   "tests": len(results), "passed": ok, "failed": failed,
                   "timed_out": int(rc) in (124, 137),
                   "tests_per_s": round(len(results) / float(secs), 3) if float(secs) > 0 and results else None})
demos = []
dp = os.path.join(outdir, "demos.tsv")
if os.path.exists(dp):
    for line in open(dp):
        name, rc, secs, png, _ = line.rstrip("\n").split("\t")
        demos.append({"name": name, "exit_code": int(rc), "wall_s": float(secs), "screenshot": png == "1",
                      "timed_out": int(rc) in (124, 137)})
dev = ""
for fn in ("smoke.err", "smoke.out"):
    p = os.path.join(outdir, fn)
    if os.path.exists(p):
        for line in open(p, errors="replace"):
            if ".prx" in line:
                continue
            m = re.search(r"(?:Vulkan|Physical device|Selected device|Adapter|Driver)[^\n]*", line, re.I)
            if m:
                dev = m.group(0).strip()[:200]
                break
    if dev:
        break
formal_groups = [g for g in groups if g["name"].startswith("gpu_")]
tot = sum(g["tests"] for g in formal_groups); okc = sum(g["passed"] for g in formal_groups)
smoke_ok = (smoke_rc == 0 and smoke_status == "ok")
res = {"test": "ppsspp_vulkan", "graphics": gfx, "status": "ok" if smoke_ok else "fail",
       "smoke_exit_code": smoke_rc, "smoke_status": smoke_status, "device_hint": dev,
       "gpu_tests_total": tot, "gpu_tests_passed": okc, "gpu_tests_excludes_smoke": True,
       "groups": groups, "demos": demos}
with open(os.path.join(outdir, "ppsspp_vulkan.json"), "w") as f:
    json.dump(res, f, indent=1, sort_keys=True)
print(json.dumps(res, sort_keys=True))
sys.exit(0 if smoke_ok else 1)
PY
