#!/usr/bin/env python3
"""Extract vkd3d-proton's Vulkan requirements from libs/vkd3d/device.c into vkd3d_required_exts.json.

usage: gen_vkd3d_required_exts.py <vkd3d-proton-checkout> <tag> > vkd3d_required_exts.json
Required = hard `return E_INVALIDARG` checks (device.c) + VKD3D_MIN_API_VERSION (include/vkd3d.h).
Optional = rows of optional_device_extensions[] that are unconditional (VK_EXTENSION / VK_EXTENSION_VERSION),
minus *_win32 (not applicable on Linux) -- missing ones only disable D3D12 features/perf paths.
"""
import json, re, subprocess, sys

if len(sys.argv) != 3:
    raise SystemExit("usage: gen_vkd3d_required_exts.py <vkd3d-proton-checkout> <tag>")
root, tag = sys.argv[1], sys.argv[2]
dev = open(f"{root}/libs/vkd3d/device.c").read().split("\n")
commit = subprocess.check_output(["git", "-C", root, "rev-parse", "HEAD"], text=True).strip()
hdr = open(f"{root}/include/vkd3d.h").read().split("\n")
minapi = next(((i + 1, l.strip()) for i, l in enumerate(hdr) if "define VKD3D_MIN_API_VERSION" in l), None)
if minapi is None:
    raise SystemExit("VKD3D_MIN_API_VERSION not found in include/vkd3d.h")

def line_of(pat, start=0):
    for i in range(start, len(dev)):
        if pat in dev[i]:
            return i + 1
    raise SystemExit("pattern not found: " + pat)

# --- optional device extension table
start = line_of("optional_device_extensions[] =")
end = next(i for i in range(start, len(dev)) if dev[i].startswith("};"))
opt, cond = [], []
for i in range(start, end):
    m = re.match(r"\s*VK_EXTENSION(_[A-Z]+)?\((\w+),\s*(\w+)(?:,.*)?\),", dev[i])
    if not m:
        continue
    name = "VK_" + m.group(3)
    if name.endswith("_win32"):
        continue
    (cond if m.group(1) in ("_COND",) else opt).append({"name": name, "line": i + 1})

# --- hard feature/extension requirements; (extension, [vulkaninfo feature keys], source line of the ERR)
def req(ext, feats, err_pat, why):
    return {"extension": ext, "features": feats, "why": why, "line": line_of(err_pat)}

required_checks = [
    req("VK_EXT_vertex_attribute_divisor", ["vertexAttributeInstanceRateDivisor", "vertexAttributeInstanceRateZeroDivisor"], "Lacking support for VK_EXT_vertex_attribute_divisor", "E_INVALIDARG if missing"),
    req("VK_EXT_transform_feedback", ["transformFeedback", "transformFeedbackQueries(property)"], "Lacking support for transform feedback", "E_INVALIDARG if transformFeedbackQueries is false"),
    req(None, ["storageTexelBufferOffsetSingleTexelAlignment|storageTexelBufferOffsetAlignmentBytes==1", "uniformTexelBufferOffsetSingleTexelAlignment|uniformTexelBufferOffsetAlignmentBytes==1"], "Lacking support for single texel alignment", "Vulkan 1.3 properties"),
    req(None, ["samplerMirrorClampToEdge"], "samplerMirrorClampToEdge is not supported", "Vulkan 1.2 feature"),
    req("VK_EXT_robustness2", ["robustBufferAccess2", "robustImageAccess2", "nullDescriptor"], "Robustness2 features not supported", "E_INVALIDARG if missing"),
    req(None, ["shaderDrawParameters"], "shaderDrawParameters is not supported", "Vulkan 1.1 feature"),
    req("VK_KHR_push_descriptor", [], "Push descriptors are not supported", "E_INVALIDARG if missing"),
    req("VK_KHR_maintenance5", ["maintenance5"], "maintenance5 and/or maintenance6 not supported", "E_INVALIDARG if missing"),
    req("VK_KHR_maintenance6", ["maintenance6"], "maintenance5 and/or maintenance6 not supported", "E_INVALIDARG if missing"),
]
required_exts = sorted({r["extension"] for r in required_checks if r["extension"]} | {"VK_KHR_swapchain"})

out = {
    "vkd3d_proton_version": tag,
    "source_commit": commit,
    "source_files": {"device": "libs/vkd3d/device.c", "min_api": f"include/vkd3d.h:{minapi[0]}"},
    "min_vulkan_api": "1.3",
    "min_vulkan_api_source": minapi[1],
    "note": "VK_KHR_swapchain (+ VK_KHR_surface and a WSI platform ext) is requested by the application/Wine winevulkan side, not by device.c; listed for presenting.",
    "required_extensions": required_exts,
    "required_checks": required_checks,
    "optional_extensions": opt,
    "conditional_debug_extensions": cond,
}
json.dump(out, sys.stdout, indent=1)
print()
