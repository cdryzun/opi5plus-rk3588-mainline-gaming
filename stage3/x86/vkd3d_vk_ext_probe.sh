#!/usr/bin/env bash
# vkd3d_vk_ext_probe.sh - compare the board's Vulkan device against vkd3d-proton's hard requirements.
# Runs on the Debian arm64 board (needs vulkaninfo + python3; jq optional). Read-only, no GPU load.
#   ./vkd3d_vk_ext_probe.sh                      # runs `vulkaninfo`, prints JSON
#   ./vkd3d_vk_ext_probe.sh --device 1           # pick GPU index when several are listed
#   ./vkd3d_vk_ext_probe.sh --input saved.txt    # parse a saved `vulkaninfo` text / `vulkaninfo --json` file
#   ./vkd3d_vk_ext_probe.sh --required FILE      # default: vkd3d_required_exts.json next to this script
# stdout: {"required":[...],"missing":[...],"optional_missing":[...],"vkd3d_proton_version":"...", ...extra}
# exit: 0 = nothing required is missing, 2 = required missing, 1 = could not collect Vulkan info
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REQ="$HERE/vkd3d_required_exts.json"; INPUT=""; DEV=0
while [ $# -gt 0 ]; do
  case "$1" in
    --required) REQ="$2"; shift 2;;
    --input)    INPUT="$2"; shift 2;;
    --device)   DEV="$2"; shift 2;;
    -h|--help)  sed -n 2,12p "$0"; exit 0;;
    *) echo "unknown arg: $1" >&2; exit 1;;
  esac
done
[ -r "$REQ" ] || { echo "missing $REQ" >&2; exit 1; }
command -v python3 >/dev/null || { echo "python3 required" >&2; exit 1; }
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
if [ -z "$INPUT" ]; then
  command -v vulkaninfo >/dev/null || { echo "vulkaninfo not found (apt install vulkan-tools)" >&2; exit 1; }
  vulkaninfo > "$TMP/vi.txt" 2> "$TMP/vi.err" || { cat "$TMP/vi.err" >&2; echo "vulkaninfo failed" >&2; exit 1; }
  INPUT="$TMP/vi.txt"
fi
python3 - "$REQ" "$INPUT" "$DEV" <<'PY'
import json, re, sys
req = json.load(open(sys.argv[1])); text = open(sys.argv[2], errors="replace").read(); devidx = int(sys.argv[3])

exts, feats, api, dev_name = set(), {}, None, ""
sel_idx = devidx
def decode_vk_api(v):
    if isinstance(v, int) and not isinstance(v, bool):
        return f"{(v >> 22) & 0x7f}.{(v >> 12) & 0x3ff}.{v & 0xfff}"
    s = str(v)
    if s.isdigit():
        iv = int(s)
        if iv >= (1 << 22):
            return f"{(iv >> 22) & 0x7f}.{(iv >> 12) & 0x3ff}.{iv & 0xfff}"
    return s

def put(k, v):
    feats.setdefault(k, v)

if text.lstrip().startswith("{"):                      # vulkaninfo --json (device profile) flavour
    j = json.loads(text)
    cap_map = j.get("capabilities") or {}
    if not isinstance(cap_map, dict) or not cap_map:
        print("error: JSON input missing 'capabilities' object", file=sys.stderr)
        sys.exit(1)
    profiles = j.get("profiles")
    if isinstance(profiles, dict) and len(profiles) > 0:
        prof_names = list(profiles.keys())
        if devidx < 0 or devidx >= len(prof_names):
            print(f"error: requested --device {devidx} out of range for JSON input with {len(prof_names)} profile(s)", file=sys.stderr)
            sys.exit(1)
        prof_obj = profiles[prof_names[devidx]]
        cap_refs = prof_obj.get("capabilities") if isinstance(prof_obj, dict) else None
        if not isinstance(cap_refs, list) or not cap_refs:
            print(f"error: profile '{prof_names[devidx]}' has no capabilities list", file=sys.stderr)
            sys.exit(1)
        selected_caps = []
        for ref in cap_refs:
            if ref not in cap_map or not isinstance(cap_map[ref], dict):
                print(f"error: profile '{prof_names[devidx]}' references missing capability '{ref}'", file=sys.stderr)
                sys.exit(1)
            selected_caps.append(cap_map[ref])
    else:
        if devidx != 0:
            print(f"error: single-device JSON input cannot satisfy --device {devidx}", file=sys.stderr)
            sys.exit(1)
        if len(cap_map) != 1:
            print(f"error: JSON input has {len(cap_map)} capability blocks without a 'profiles' selector", file=sys.stderr)
            sys.exit(1)
        selected_caps = list(cap_map.values())
    for c in selected_caps:
        for e in (c.get("extensions") or {}): exts.add(e)
        for sect in ("features", "properties"):
            sect_val = c.get(sect) or {}
            if not isinstance(sect_val, dict):
                continue
            for sv in sect_val.values():
                if isinstance(sv, dict):
                    for k, v in sv.items(): put(k, v)
                else:
                    # Handle flat {"properties": {"apiVersion": ...}} objects as well.
                    for k, v in sect_val.items(): put(k, v)
                    break
    if "apiVersion" in feats:
        api = decode_vk_api(feats["apiVersion"])
    dev_name = str(feats.get("deviceName", ""))
else:                                                   # vulkaninfo text flavour; select GPU<devidx> block
    blocks = re.split(r"^GPU(\d+):?\s*$", text, flags=re.M)
    sel = text
    if len(blocks) > 1:
        gpus = {int(blocks[i]): blocks[i + 1] for i in range(1, len(blocks) - 1, 2)}
        if devidx not in gpus:
            print(f"error: requested --device {devidx} not found; available GPU indices: {sorted(gpus)}", file=sys.stderr)
            sys.exit(1)
        sel = gpus[devidx]
    elif devidx != 0:
        print(f"error: requested --device {devidx} not found in single-device vulkaninfo output", file=sys.stderr)
        sys.exit(1)
    m_name = re.search(r"^\s*deviceName\s*[=:]\s*(.+?)\s*$", sel, flags=re.M)
    if m_name:
        dev_name = m_name.group(1)
    for m in re.finditer(r"^\s*(VK_[A-Za-z0-9]+_[A-Za-z0-9_]+)\s*:\s*extension revision", sel, flags=re.M): exts.add(m.group(1))
    for m in re.finditer(r"^\s*([A-Za-z][A-Za-z0-9_]*)\s*(?:=|:)\s*(true|false|\d+)\b", sel, flags=re.M):
        v = m.group(2); put(m.group(1), True if v == "true" else False if v == "false" else int(v))
    m = re.search(r"apiVersion\s*[=:]\s*(?:0x[0-9a-fA-F]+\s*)?\(?(\d+\.\d+(?:\.\d+)?)", sel)
    if m: api = m.group(1)

if api is None:
    print(f"error: could not determine device apiVersion for --device {devidx}", file=sys.stderr)
    sys.exit(1)

def truthy(k):
    v = feats.get(k)
    return v is True or (isinstance(v, int) and not isinstance(v, bool) and v != 0)

def feature_ok(expr):
    expr = expr.replace("(property)", "")
    for alt in expr.split("|"):
        if "==" in alt:
            k, n = alt.split("==");  
            if feats.get(k) == int(n): return True
        elif truthy(alt): return True
    return False

missing, missing_features = [], []
for e in req["required_extensions"]:
    if e not in exts: missing.append(e)
for chk in req["required_checks"]:
    for f in chk["features"]:
        if not feature_ok(f): missing_features.append(f)
minapi = tuple(int(x) for x in req["min_vulkan_api"].split("."))
if api is None or tuple(int(x) for x in api.split(".")[:2]) < minapi:
    missing.append("vulkan_api>=" + req["min_vulkan_api"])
required_exts = set(req["required_extensions"])
opt_missing = [o["name"] for o in req["optional_extensions"] if o["name"] not in exts and o["name"] not in required_exts]
out = {
    "device_index": sel_idx,
    "device_name": dev_name,
    "required": req["required_extensions"] + ["vulkan_api>=" + req["min_vulkan_api"]] +
                sorted({f for c in req["required_checks"] for f in c["features"]}),
    "missing": missing + ["feature:" + f for f in dict.fromkeys(missing_features)],
    "optional_missing": opt_missing,
    "vkd3d_proton_version": req["vkd3d_proton_version"],
    "device_api_version": api, "device_extension_count": len(exts),
}
print(json.dumps(out, indent=1))
sys.exit(2 if out["missing"] else 0)
PY
