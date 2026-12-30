# Stage 3 组件版本、构建选项与校验清单

本文档记录 Orange Pi 5 Plus（RK3588，Debian trixie arm64，4 GiB RAM / 32 GiB eMMC）Stage 3 转译与合成层全部上游版本、源码 commit、关键构建参数及许可证。

## 1. ARM64 宿主侧组件（`/opt/mgs-stage3`）

| 组件 | 版本 / Tag | 源码 Commit / 来源 | 许可证 | 关键构建选项 |
| :--- | :--- | :--- | :--- | :--- |
| Gamescope | `3.17.4` | `ValveSoftware/gamescope` `ee46987d226466de216288d63e1c2b6730493863` | BSD-2-Clause | `--prefix=/opt/mgs-stage3 --libdir=lib/aarch64-linux-gnu --buildtype=release -Db_ndebug=true -Dstrip=true -Ddrm_backend=disabled -Dsdl2_backend=disabled -Dpipewire=disabled -Dinput_emulation=disabled -Davif_screenshots=disabled -Denable_openvr_support=false -Dbenchmark=disabled -Drt_cap=enabled -Denable_tests=false -Denable_zenity=false -Denable_gamescope_wsi_layer=true`（禁用 DRM 后端规避 Valve Issue #2070；静态内置 wlroots 0.20.2 / libdrm 2.4.132 / libxkbcommon 1.13.3 / pixman 0.46.4 / libdisplay-info / vkroots） |
| Wayland（运行时随包携带） | `1.24.0` | `gitlab.freedesktop.org/wayland/wayland` tag `1.24.0` | MIT | wlroots 0.20 要求 `wayland-server >= 1.24.0`（Debian trixie 为 1.23.1）；随包安装到 `/opt/mgs-stage3/lib/aarch64-linux-gnu/libwayland-{client,server,cursor,egl}.so.*`，`gamescope` 与 WSI 层设置 `RUNPATH=/opt/mgs-stage3/lib/aarch64-linux-gnu` |
| Box64 | `v0.4.4` | `ptitSeb/box64` `2f130fab1d6e1a4ee8a71dc60cfdfcc839ad192a` | MIT | `-DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/opt/mgs-stage3 -DRK3588=ON -DARM_DYNAREC=ON -DNO_CONF_INSTALL=ON -DNOGIT=ON -DCMAKE_C_FLAGS="-mcpu=cortex-a76.cortex-a55"`（含 `RK3588` 默认开启的 `BAD_SIGNAL=ON`） |
| FEX-Emu | `FEX-2612.1` | `FEX-Emu/FEX` `89de358992ff7d14a789010f320d067866d9697d` | MIT | Clang 19 + LLD 19 交叉构建；`-DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/opt/mgs-stage3 -DBUILD_FEXCONFIG=OFF -DBUILD_TESTING=OFF -DENABLE_LTO=ON -DENABLE_CCACHE=OFF -DENABLE_OFFLINE_TELEMETRY=OFF -DBUILD_THUNKS=ON -DENABLE_CLANG_THUNKS=ON -DSKIP_THUNKS_32=ON -DX86_DEV_ROOTFS=<x86-devroot>`（含 `FEX` 及兼容软链 `FEXInterpreter -> FEX`、`FEXBash`、`FEXGetConfig`、`FEXServer`、`FEXRootFSFetcher`、`FEXpidof`；不含 Qt GUI `FEXConfig`；含 64 位 HostThunks 与 GuestThunks） |
| Vulkan-Headers（Gamescope 编译头） | `1.4.362` | FEX `External/Vulkan-Headers` `ee2ec5fd83dafce291024683b50dc89219333076` | Apache-2.0 / MIT | 仅编译期 `-isystem` 满足 Gamescope 3.17 WSI 层 `>= 1.4.335` 要求 |

### Gamescope 3.17.4 交叉构建补丁说明

1. `src/hdmi.h`：原码仅在 `HAVE_DRM` 为真时 `#include <drm_mode.h>`，在禁用 DRM 后端但链接新版本 `libdrm`（2.4.132）时会触发 `struct hdr_metadata_infoframe` / `struct hdr_output_metadata` 重定义；在构建脚本中改为统一引用 `<drm_mode.h>`。
2. `src/wlserver.cpp`：触控设备总线启发式逻辑无条件调用 `wlr_libinput_get_device_handle` / `libinput` / `libudev`，但原码把头文件包含包在 `#if HAVE_DRM` 内；改为无条件包含。
3. `patches/NoDRMStubs.cpp`：原码 `DRMBackend.cpp` 定义的 `g_nDynamicRefreshHz` 与 `cv_drm_debug_disable_explicit_sync` 被非 DRM 模块引用；在 `-Ddrm_backend=disabled` 分支补充惰性定义（值 `0` / `false`），不引入 DRM 后端代码。

### FEX-Emu FEX-2612.1 交叉构建补丁说明

1. `CMakeLists.txt` 与 `ThunkLibs/HostLibs/CMakeLists.txt`：增加 `SKIP_THUNKS_32` 选项，在纯 64 位目标板上跳过 32 位 `i686` guest/host thunk 编译，完整保留 64 位 `Vulkan`/`WaylandClient`/`GL`/`EGL`/`drm`/`asound`/`cuda`/`VDSO` HostThunks 与 GuestThunks。
2. `cmake/fex-x86_64-toolchain.cmake`：为 `ExternalProject` 内的 64 位 `GuestThunks` 注入 `--sysroot=$X86_DEV_ROOTFS` 与 `PKG_CONFIG_*`，确保 `libasound`/`libvulkan`/`libwayland-client` 等 guest thunk 头文件与库从 `fex-devroot-x86_64.tar.zst` 解析。

---

## 2. x86-64 客体侧组件（`/mnt/x86root` + `/opt/mgs-x86`）

| 组件 | 版本 / Commit | 来源 URL | 许可证 | 上游压缩包 SHA-256 |
| :--- | :--- | :--- | :--- | :--- |
| Debian trixie amd64 RootFS | `trixie`（2026-12-29，176 包） | `http://deb.debian.org/debian` | DFSG | 详见 `x86/out/fex-rootfs-x86_64.packages.txt` |
| Wine（纯 64 位裁剪） | `11.0`（`wine-11.0-amd64.tar.xz`） | `https://github.com/Kron4ek/Wine-Builds/releases/download/11.0/wine-11.0-amd64.tar.xz` | LGPL-2.1-or-later | `632f2c8e9150841c26d277000e76b82c425cd4564bfb050780705b9d37b2567f` |
| DXVK（x64 `d3d9/10core/11/dxgi`） | `v3.2.1` | `https://github.com/doitsujin/dxvk/releases/download/v3.2.1/dxvk-3.2.1.tar.gz` | zlib | `18798917339c189a6b310f7f72a52fb85bbffc3b2c947b7934b5d271e522405c` |
| vkd3d-proton（x64 `d3d12/d3d12core`） | `v3.2`（`16ff748bd71a8662ac993fdf66f79370357608c4`） | `https://github.com/HansKristian-Work/vkd3d-proton/releases/download/v3.2/vkd3d-proton-3.2.tar.zst` | LGPL-2.1-or-later | `48c7bec7ce0846d045d97998a66a9d1a34bc7643ef6dae75a3cb81e810d08d9b` |
| 自编 D3D9 / D3D11 / D3D12 基准 | 本仓 `stage3/x86/tests/` | 自研（`x86_64-w64-mingw32-g++` 静态链接 libgcc/libstdc++） | 同本仓 | 见分发校验表 |

---

## 3. 分发产物清单（`http_share` / `SHA256SUMS`）

分发目录：`<build-host>:<work-dir>/http_share/`（只读 HTTP：`http://198.51.100.10:18888/`）。最终精确字节数与 SHA-256 以打包完成后写入的 `SHA256SUMS` 及 [README.md](README.md) 第 0 节为准。
