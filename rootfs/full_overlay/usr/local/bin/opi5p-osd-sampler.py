#!/usr/bin/env python3
import glob
import os
import re
import time

OUT_DIR = "/run/opi5p-osd"
os.makedirs(OUT_DIR, exist_ok=True)
_client_subqueues_cache = {}


def read_int(path, default=0):
    try:
        with open(path, "r", encoding="utf-8") as f:
            return int(f.read().strip())
    except OSError:
        return default


def detect_subqueues(cid, pid):
    key = (cid, pid)
    cached = _client_subqueues_cache.get(key)
    if cached is not None:
        return cached
    # PanVK allocates 3 CSF subqueues (VERTEX_TILER, FRAGMENT, COMPUTE); Panfrost GLES uses 2.
    subqueues = 2.0
    try:
        with open(f"/proc/{pid}/maps", "r", encoding="utf-8", errors="ignore") as f:
            maps = f.read()
        if "libvulkan_panfrost.so" in maps or "libvulkan.so" in maps:
            subqueues = 3.0
    except OSError:
        pass
    _client_subqueues_cache[key] = subqueues
    if len(_client_subqueues_cache) > 256:
        _client_subqueues_cache.clear()
    return subqueues


def read_panthor_clients():
    # Return dict: cid -> (eng_ns, cyc, subqueues, pid)
    clients = {}
    for p in glob.glob("/proc/[0-9]*/fdinfo/*"):
        try:
            with open(p, "r", encoding="utf-8", errors="ignore") as f:
                txt = f.read()
        except OSError:
            continue
        if "drm-driver:\tpanthor" not in txt and "drm-driver: panthor" not in txt:
            continue
        m_cid = re.search(r"^drm-client-id:\s*(\d+)", txt, re.M)
        if not m_cid:
            continue
        cid = m_cid.group(1)
        pid = p.split("/")[2]
        m_eng = re.search(r"^drm-engine-panthor:\s*(\d+)\s*ns", txt, re.M)
        m_cyc = re.search(r"^drm-cycles-panthor:\s*(\d+)", txt, re.M)
        eng = int(m_eng.group(1)) if m_eng else 0
        cyc = int(m_cyc.group(1)) if m_cyc else 0
        sq = detect_subqueues(cid, pid)
        prev = clients.get(cid)
        if prev is None or (eng, cyc) > (prev[0], prev[1]):
            clients[cid] = (eng, cyc, sq, pid)
    return clients


def atomic_write(path, content):
    tmp = f"{path}.tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        f.write(content)
    os.replace(tmp, path)


prev_t = time.monotonic_ns()
prev_clients = read_panthor_clients()
atomic_write(f"{OUT_DIR}/gpu_load.txt", "0% 300MHz\n")
atomic_write(f"{OUT_DIR}/gpu_temp.txt", "0.0C\n")
atomic_write(f"{OUT_DIR}/soc_temp.txt", "0.0C\n")

while True:
    time.sleep(1.0)
    now_t = time.monotonic_ns()
    cur_clients = read_panthor_clients()
    dt_ns = max(1, now_t - prev_t)

    norm_ratio = 0.0
    raw_ratio = 0.0
    parts = []
    for cid, (eng, cyc, sq, pid) in cur_clients.items():
        if cid in prev_clients:
            p_eng = prev_clients[cid][0]
            d_eng = max(0, eng - p_eng)
            r_raw = d_eng / dt_ns
            r_norm = r_raw / sq
            raw_ratio += r_raw
            norm_ratio += r_norm
            if r_raw > 0.001:
                parts.append(f"c{cid}(sq={int(sq)}):{r_raw*100:.1f}%->{r_norm*100:.1f}%")

    prev_t = now_t
    prev_clients = cur_clients

    gpu_temp_c = read_int("/sys/class/thermal/thermal_zone5/temp") / 1000.0
    soc_temp_c = read_int("/sys/class/thermal/thermal_zone0/temp") / 1000.0
    gpu_freq_mhz = read_int("/sys/class/devfreq/fb000000.gpu/cur_freq") / 1_000_000.0
    pct = max(0.0, min(100.0, norm_ratio * 100.0))

    atomic_write(f"{OUT_DIR}/gpu_load.txt", f"{pct:.0f}% {gpu_freq_mhz:.0f}MHz\n")
    atomic_write(f"{OUT_DIR}/gpu_temp.txt", f"{gpu_temp_c:.1f}C\n")
    atomic_write(f"{OUT_DIR}/soc_temp.txt", f"{soc_temp_c:.1f}C\n")
    atomic_write(
        f"{OUT_DIR}/debug.txt",
        f"pct={pct:.1f}% raw={raw_ratio*100:.1f}% freq={gpu_freq_mhz:.0f}MHz gpu={gpu_temp_c:.1f}C soc={soc_temp_c:.1f}C [{' '.join(parts)}]\n",
    )
