# VERSIONS - stage2 native ARM64 games / emulators

| Component | Version | Source | License | Notes |
| :--- | :--- | :--- | :--- | :--- |
| vkQuake | 1.38.0 | https://github.com/Novum/vkQuake/archive/refs/tags/1.38.0.tar.gz (latest release at build time) | GPL-2.0-or-later | meson cross build, SDL2 (SDL3 disabled), Vulkan, mpg123/vorbis/flac/opus codecs |
| Quake 1 shareware data | v1.06 (`id1/pak0.pak`, 18 689 235 bytes) | `quake106.zip` from the id Software idgames archive mirror https://youfailit.net/pub/idgames/idstuff/quake/quake106.zip (LHA-unpacked `resource.1`) | id Software shareware licence (`LICINFO.TXT`, redistribution of the unmodified shareware package allowed) | md5 `5906e5998fc3d896ddaf5e6a62e03abb`. The commercial `pak1.pak` is NOT included and never downloaded |
| SuperTuxKart | 1.5 | https://github.com/supertuxkart/stk-code/releases/download/1.5/SuperTuxKart-1.5-src.tar.gz (latest release; source tarball already contains stk-assets) | GPL-3.0+ (code), CC-BY-SA / CC0 / GPL (assets, see `data/licenses.txt`) | cmake cross build, `-DBUILD_RECORDER=OFF -DUSE_WIIUSE=OFF -DUSE_GLES2=ON`, Vulkan "ge" renderer via system shaderc |
| PPSSPP (PPSSPPHeadless) | v2.0.2 | https://github.com/hrydgard/ppsspp/releases/download/v2.0.2/ppsspp-2.0.2.tar.xz (latest release; tarball includes submodules) | GPL-2.0-or-later | cmake cross build, `-DHEADLESS=ON`, SDL3 from trixie, bundled FFmpeg built from source |
| pspautotests | git `master` (`939bd34f73d84cb3ce2c3265e47024457a6cf748`, also in `doc/pspautotests.rev`) | https://github.com/hrydgard/pspautotests | see `data/pspautotests/LICENSE.txt` (upstream placeholder text) | only the GPU/CPU test subset + 4 small 3D sample demos are shipped |
| Dolphin | NOT built | - | - | see README, "Dolphin" |

Build-host helpers (not shipped):

| Tool | Version | Why |
| :--- | :--- | :--- |
| Vulkan-Headers | vulkan-sdk-1.4.370.0 | vkQuake 1.38 requires Vulkan dev files >= 1.4.341, Debian trixie has 1.4.309. Headers overlaid into the derived sysroot, loader stays trixie `libvulkan1` |
| LunarG Vulkan SDK x86_64 tools (`glslang`, `spirv-opt`) | 1.4.370.0 | vkQuake's meson requires `spirv-opt --canonicalize-ids` (trixie spirv-tools too old) |
| Debian trixie arm64 sysroot | `mgs-sysroot:trixie-arm64` + extras | derived sysroot `gamestack/sysroot-gs-games2` (see `build/Dockerfile.sysroot-gs-games`) |
| GCC | 14.2.0 (aarch64-linux-gnu cross, `-mcpu=cortex-a76.cortex-a55 -O2/-O3`) | |
