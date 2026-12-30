#!/usr/bin/env python3
"""Compute frame-time statistics from a SuperTuxKart log produced with
`--log=1 --fps-debug --profile-time=N` and print one JSON object.

STK (MainLoop::getLimitedDt) logs one line per rendered frame:
    [verbose  ] fps: time 12.345 distance 51.2 dt 0.016667 fps 60.0
    [verbose  ] fps: time 12.361 dt 0.016667 fps 60.0
`dt` is the wall-clock duration of the previous main-loop iteration in seconds.

ProfileWorld also prints "Number of frames: N time T, Average FPS: F", but N counts
physics ticks (fixed 120 Hz game clock), NOT rendered frames, so it is reported only as
`stk_reported_*` for reference and must not be used as the FPS result.

Usage: parse_stk_profile.py LOG [--warmup SEC] [--renderer NAME] [--exit-code N]
"""
import argparse
import json
import math
import re
import sys

FRAME_RE = re.compile(r"\bfps: time ([0-9.eE+-]+)(?: distance [0-9.eE+-]+)? dt ([0-9.eE+-]+) fps ([0-9.eE+-]+|inf|nan)")
STK_AVG_RE = re.compile(r"Number of frames: (\d+) time ([0-9.eE+-]+), Average FPS: ([0-9.eE+-]+)")
MINMAXAV_RE = re.compile(r"\bmin ([0-9.eE+-]+)\s+max ([0-9.eE+-]+)\s+av ([0-9.eE+-]+)")


def pct(sorted_vals, p):
    """Linear-interpolated percentile (p in 0..100) of an ascending list."""
    if not sorted_vals:
        return None
    k = (len(sorted_vals) - 1) * p / 100.0
    lo, hi = math.floor(k), math.ceil(k)
    if lo == hi:
        return sorted_vals[int(k)]
    return sorted_vals[lo] + (sorted_vals[hi] - sorted_vals[lo]) * (k - lo)


def low_fps(sorted_asc, frac):
    """FPS of the slowest `frac` of frames: 1 / mean(frame time of worst frac)."""
    n = max(1, int(round(len(sorted_asc) * frac)))
    worst = sorted_asc[-n:]
    return 1.0 / (sum(worst) / len(worst))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("log")
    ap.add_argument("--warmup", type=float, default=2.0,
                    help="skip frames with game time below this (shader/texture warm-up)")
    ap.add_argument("--renderer", default="")
    ap.add_argument("--exit-code", type=int, default=None)
    ap.add_argument("--expected-seconds", type=float, default=None)
    a = ap.parse_args()

    times, ts = [], []
    skipped = 0
    stk_frames = stk_time = stk_fps = None
    with open(a.log, "r", errors="replace") as f:
        for line in f:
            m = FRAME_RE.search(line)
            if m:
                gt, dt = float(m.group(1)), float(m.group(2))
                if gt < a.warmup or dt <= 0:
                    skipped += 1
                    continue
                times.append(dt)
                ts.append(gt)
                continue
            m = STK_AVG_RE.search(line)
            if m:
                stk_frames, stk_time, stk_fps = int(m.group(1)), float(m.group(2)), float(m.group(3))

    span_s = round(ts[-1] - ts[0], 3) if len(ts) >= 2 else 0.0
    min_span = max(0.0, a.expected_seconds - a.warmup - 5.0) if a.expected_seconds is not None else 0.0
    complete = (len(times) >= 30) and (
        a.expected_seconds is None or (stk_frames is not None and span_s >= min_span)
    )
    cleanup_crash = (a.exit_code == 139 and complete)
    # Only the OpenGL ES (Panfrost) backend has the known post-profile cleanup segfault;
    # Vulkan exits cleanly (0) so any non-zero Vulkan exit must fail to catch regressions.
    cleanup_crash_exempt = (cleanup_crash and a.renderer == "opengl")
    exit_ok = (a.exit_code in (None, 0)) or cleanup_crash_exempt
    status = "ok" if (complete and exit_ok) else "fail"
    out = {
        "test": "stk_profile",
        "renderer": a.renderer,
        "exit_code": a.exit_code,
        "complete": complete,
        "cleanup_crash": cleanup_crash,
        "cleanup_crash_exempt": cleanup_crash_exempt,
        "status": status,
        "frames": len(times),
        "warmup_skipped_frames": skipped,
        "stk_reported_ticks": stk_frames,
        "stk_reported_time_s": stk_time,
        "stk_reported_avg_tick_rate": stk_fps,
    }
    if times:
        ft = sorted(times)
        total = sum(times)
        out.update({
            "measured_seconds": round(total, 3),
            "game_time_span_s": span_s,
            "avg_fps": round(len(times) / total, 2),
            "min_fps": round(1.0 / ft[-1], 2),
            "max_fps": round(1.0 / ft[0], 2),
            "p50_frame_ms": round(pct(ft, 50) * 1000, 3),
            "p95_frame_ms": round(pct(ft, 95) * 1000, 3),
            "p99_frame_ms": round(pct(ft, 99) * 1000, 3),
            "max_frame_ms": round(ft[-1] * 1000, 3),
            "one_percent_low_fps": round(low_fps(ft, 0.01), 2),
            "point1_percent_low_fps": round(low_fps(ft, 0.001), 2),
        })
    json.dump(out, sys.stdout, sort_keys=True)
    sys.stdout.write("\n")
    return 0 if out["status"] == "ok" else 1


if __name__ == "__main__":
    sys.exit(main())
