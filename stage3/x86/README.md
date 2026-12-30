# Stage 3 x86-64 运行时资产（FEX-Emu / Box64 + Wine + DXVK + vkd3d-proton）

本文档记录 RK3588（Orange Pi 5 Plus，4 GiB RAM / 32 GiB eMMC，Debian trixie arm64）Stage 3 转译层的 x86-64 侧交付物：只读 EROFS 客体根文件系统、64 位 Wine + DXVK + vkd3d-proton 运行包、Direct3D 9/11/12 自动化测试程序，以及板端 Vulkan 扩展探测脚本。

---

## 0. 产物清单与校验值

所有预构建产物位于 `<build-host>:<work-dir>/gamestack/stage3/x86/out/`（总校验表 `out/SHA256SUMS`）：

| 产物 | 用途 | 大小 | SHA-256 |
| :--- | :--- | :--- | :--- |
| `fex-rootfs-x86_64.erofs` | 默认客体 rootfs（Debian trixie amd64，`lz4hc,9`，解压前 124 MiB / 176 包） | 53.1 MiB (`55,660,544 B`) | `65dc034a8f47c422d07322feddcf1b0a4df7723b96d210f284f8045917a3561a` |
| `fex-rootfs-x86_64.zstd.erofs` | 同内容高压缩版（`zstd,level=15`，需板端 `CONFIG_EROFS_FS_ZIP_ZSTD=y`） | 40.4 MiB (`42,369,024 B`) | `e680324ff6861a0b4b5998e97f730f7562d8485fc8f7d4f87f2c6f1e3f6618a8` |
| `fex-devroot-x86_64.tar.zst` | FEX `X86_DEV_ROOTFS` 交叉构建 sysroot（含 Vulkan/X11/Wayland/ALSA/GL/EGL/SDL2 头文件） | 178.0 MiB (`186,622,031 B`) | `4f4432b6bb313d837786882cf15690c0f9033cd676a86e83472337be2acea146` |
| `wine-dxvk-vkd3d-x86_64.tar.zst` | 64 位 Wine + DXVK + vkd3d-proton + 测试程序 + 脚本（顶层目录 `mgs-x86/`，解压 308 MiB） | 49.8 MiB (`52,191,185 B`) | `6f6e96628985e94141f64a7a3ed7d22e40072950ce195eac3f858e616b9d9839` |
| `tests/d3d9_tri.exe` | D3D9 固定管线旋转三角形基准（静态链接 libgcc/libstdc++） | 208 KiB (`212,992 B`) | `632f06c2f7cac75af688dd3c52d31464ed63343e9c78f52b6d26a744a78624e4` |
| `tests/d3d11_tri.exe` | D3D11 旋转三角形基准（内嵌 SM4.0 DXBC 字节码） | 211 KiB (`216,064 B`) | `569db06f2e12ab9e419faac536696ea35df949476206fddecfdd1c4d8c508a14` |
| `tests/d3d12_probe.exe` | D3D12 Feature Level 探测（12_2 逐级至 11_0）+ Swapchain 清屏循环 | 211 KiB (`215,552 B`) | `fe88b91d82fbe15620ced4e13a809ed93dd0a44f537b46f9ecf0938c0b4243c1` |
| `vkd3d_vk_ext_probe.sh` | 板端 arm64 Vulkan 扩展/特性合规探测脚本（纯 bash + python3） | 4.6 KiB (`4,739 B`) | `3348abc7e0385bc9797f4511b23fc0b86932da2598ce82a8b6864906ec27f545` |
| `vkd3d_required_exts.json` | 从 `vkd3d-proton v3.2` 源码静态提取的必需/可选扩展表 | 7.9 KiB (`8,039 B`) | `28ae2a3f88a372c611f6d599370db259f499ed268dc639db0682624e1f5c3d7a` |

---

## 1. 上游组件来源、版本与许可证

| 组件 | 版本 / Commit | 来源 URL | 许可证 | 上游压缩包 SHA-256 |
| :--- | :--- | :--- | :--- | :--- |
| Debian trixie amd64 | trixie (`debootstrap` 2026-12-29) | `http://deb.debian.org/debian` | DFSG（详见 `out/fex-rootfs-x86_64.packages.txt`） | 见包清单 |
| Wine | `11.0` (`wine-11.0-amd64.tar.xz`) | `https://github.com/Kron4ek/Wine-Builds/releases/download/11.0/wine-11.0-amd64.tar.xz` | LGPL-2.1-or-later | `632f2c8e9150841c26d277000e76b82c425cd4564bfb050780705b9d37b2567f` |
| DXVK | `v3.2.1` (`dxvk-3.2.1.tar.gz`) | `https://github.com/doitsujin/dxvk/releases/download/v3.2.1/dxvk-3.2.1.tar.gz` | zlib | `18798917339c189a6b310f7f72a52fb85bbffc3b2c947b7934b5d271e522405c` |
| vkd3d-proton | `v3.2` (`16ff748bd71a8662ac993fdf66f79370357608c4`) | `https://github.com/HansKristian-Work/vkd3d-proton/releases/download/v3.2/vkd3d-proton-3.2.tar.zst` | LGPL-2.1-or-later | `48c7bec7ce0846d045d97998a66a9d1a34bc7643ef6dae75a3cb81e810d08d9b` |
| FEX-Emu（仅用于核对 thunk 约定） | `8e471a8be34f38c0a585257e6177caeb2f67a980` | `https://github.com/FEX-Emu/FEX` | MIT | 仅源码查证 |

---

## 2. FEX-Emu 与 Box64 的 Vulkan 路径结论

在 ARM64 宿主（RK3588 Mali-G610 / PanVK）上运行 x86-64 Wine + DXVK/vkd3d-proton，核心矛盾在于 **x86-64 侧不存在 PanVK 驱动**（PanVK 仅存在于 ARM64 宿主侧 Mesa），在 x86-64 侧放软件 lavapipe 没有硬件加速意义。核对 FEX-Emu 上游源码（`8e471a8`，`CMakeLists.txt`、`Data/ThunksDB.json`、`Source/Tools/LinuxEmulation/LinuxSyscalls/FileManagement.cpp`、`FEXCore/Source/Interface/Config/Config.cpp`）及 Box64 机制后，两条路径结论如下：

### 2.1 Box64 路径（首选出首帧）

- Box64 内置 `wrappedvulkan`（以及 X11/Wayland/ALSA/Pulse/SDL2 wrapper），当 x86-64 侧 `winevulkan.so` `dlopen("libvulkan.so.1")` 时，Box64 直接拦截并桥接到 ARM64 宿主的 `libvulkan.so.1`（进而加载 `/opt/mesa-main/share/vulkan/icd.d/panfrost_icd.aarch64.json`）。
- **无需 x86-64 Vulkan ICD，也无需额外编译 thunk 库**；仅需挂载同一份 `fex-rootfs-x86_64.erofs` 并把 `$MGS_ROOTFS_MNT/usr/lib/x86_64-linux-gnu` 加入 `BOX64_LD_LIBRARY_PATH`，为非 wrapped 的 x86-64 库（如 `libgnutls`、`libfreetype`、`libfontconfig`、`libxkbregistry`、`libcups`、`libdbus` 等）提供动态库解析。

### 2.2 FEX-Emu 路径（必须开启 Vulkan Thunks）

- FEX-Emu 在关闭 thunks 时无法调用 ARM64 PanVK，因此构建 FEX 本体时**必须**开启：
  - `-DBUILD_THUNKS=ON -DENABLE_CLANG_THUNKS=ON`（需宿主构建环境具备 `clang` + `lld`）
  - `-DX86_64_TOOLCHAIN_FILE=<x86_64 clang toolchain>`
  - `-DX86_DEV_ROOTFS=<解压后的 fex-devroot-x86_64.tar.zst 目录>`（提供 x86-64 `vulkan/vulkan.h`、X11/xcb/drm/wayland-client/asound/GL/EGL 头文件与 `.so`）
- Thunk 产物安装位置（由 FEX `install` 目标装在 **ARM64 宿主侧**，不在 EROFS 镜像内）：
  - Guest thunk 库：`<prefix>/share/fex-emu/GuestThunks/libvulkan-guest.so`（以及 `libwayland-client-guest.so`、`libGL-guest.so` 等）
  - Host thunk 库：`<prefix>/lib/aarch64-linux-gnu/fex-emu/HostThunks/libvulkan-host.so`
- 运行时映射机制（`Data/ThunksDB.json` + `FileManagement.cpp:275`）：
  - FEX 读取 `ThunksDB` 配置，将宿主侧 `ThunkGuestLibs/libvulkan-guest.so` **按路径虚拟 overlay** 到客体 rootfs 的 `/usr/lib/x86_64-linux-gnu/libvulkan.so` 与 `/usr/lib/x86_64-linux-gnu/libvulkan.so.1`。
  - 因此 `fex-rootfs-x86_64.erofs` 内**无需也不应预装** guest thunk `.so`；镜像内保留标准 Debian `libvulkan1` 作为路径占位，并预留 `/usr/lib/x86_64-linux-gnu/fex-emu/GuestThunks/`、`/usr/share/vulkan/icd.d/`、`/etc/vulkan/icd.d/` 目录约定。

### 2.3 FEX RootFS 挂载方式（推荐内核原生挂载目录）

核对 `Source/Common/FileFormatCheck.cpp` 与 `Source/Tools/FEXConfig/Main.cpp`：FEX 的 `Config.json` 中 `RootFS` 字段既接受已挂载目录，也接受 `.ero` / `.sqsh` 镜像文件。但传入镜像文件时，FEX 会通过 `FEXServer` 拉起 `erofsfuse` / `squashfuse` 走用户态 FUSE，增加内存占用与路径延迟。

板端内核已内置 `CONFIG_EROFS_FS=y` 与 `CONFIG_EROFS_FS_ZIP_ZSTD=y`，推荐直接用内核原生 `erofs` 挂载为只读目录：

```bash
mkdir -p /mnt/x86root
mount -t erofs -o ro,loop /opt/mgs-stage3/fex-rootfs-x86_64.erofs /mnt/x86root
# 如需节省 ~12.7 MiB eMMC 空间，可改挂 fex-rootfs-x86_64.zstd.erofs（同一 mount 命令）
```

随后配置 `~/.fex-emu/Config.json`（假设 FEX 安装前缀为 `/opt/mgs-stage3`）：

```json
{
  "Config": {
    "RootFS": "/mnt/x86root",
    "ThunkHostLibs": "/opt/mgs-stage3/lib/fex-emu/HostThunks",
    "ThunkGuestLibs": "/opt/mgs-stage3/share/fex-emu/GuestThunks"
  },
  "ThunksDB": {
    "Vulkan": 1,
    "WaylandClient": 1
  }
}
```

---

## 3. 板端部署与运行方式

### 3.1 解压与目录结构

```bash
tar -C /opt --zstd -xf wine-dxvk-vkd3d-x86_64.tar.zst
```

解压后顶层目录为 `/opt/mgs-x86/`：

- `wine/bin/wine`、`wine/bin/wineserver`、`wine/lib/wine/x86_64-{unix,windows}/`（纯 64 位，已裁掉 `i386-*`、头文件、`.a` 静态/导入库、开发工具、man 文档与 mono/gecko）
- `dxvk/x64/{d3d9,d3d10core,d3d11,dxgi}.dll`
- `vkd3d-proton/x64/{d3d12,d3d12core}.dll`
- `tests/{d3d9_tri,d3d11_tri,d3d12_probe}.exe`
- `setup_prefix.sh`、`run_demo.sh`、`mgs_env.sh`
- `vkd3d_vk_ext_probe.sh`、`vkd3d_required_exts.json`
- `MANIFEST.txt`、`licenses/`

### 3.2 一键初始化 Prefix 与运行 Demo

`mgs_env.sh` 支持环境变量：`MGS_STAGE3`（默认 `/opt/mgs-stage3`，若存在 `$MGS_STAGE3/bin` 自动加入 `PATH`）、`MGS_ROOTFS_MNT`（默认 `/mnt/x86root`）、`MGS_X86_ROOT`（默认脚本所在目录），并透传 `VK_ICD_FILENAMES`、`DISPLAY`、`WAYLAND_DISPLAY`。

```bash
# 先启用主线 Mesa PanVK 环境（示例）
source /opt/mesa-main/mesa-env.sh on panvk

# 1) 探测板端 Vulkan 驱动是否满足 vkd3d-proton v3.2 硬需求
/opt/mgs-x86/vkd3d_vk_ext_probe.sh

# 2) 初始化最小 64 位 Wine Prefix（禁用 mono/gecko/winemenubuilder）
/opt/mgs-x86/setup_prefix.sh --runner box64 /var/tmp/mgs-prefix

# 3) 运行 D3D9 / D3D11 / D3D12 基准（stdout 仅输出单行 JSON）
/opt/mgs-x86/run_demo.sh --runner box64 --prefix /var/tmp/mgs-prefix d3d9 10
/opt/mgs-x86/run_demo.sh --runner box64 --prefix /var/tmp/mgs-prefix d3d11 10
/opt/mgs-x86/run_demo.sh --runner box64 --prefix /var/tmp/mgs-prefix d3d12 10

# 切换 FEX-Emu 运行（需先写好 ~/.fex-emu/Config.json）
/opt/mgs-x86/run_demo.sh --runner fex --prefix /var/tmp/mgs-prefix d3d11 10
```

等价手动单行命令：

```bash
# Box64
WINEPREFIX=/var/tmp/mgs-prefix WINEARCH=win64 WINEDEBUG=-all \
  WINEDLLOVERRIDES="mscoree,mshtml,winemenubuilder.exe=d;d3d9,d3d10core,d3d11,dxgi,d3d12,d3d12core=n,b" \
  DXVK_LOG_LEVEL=warn DXVK_LOG_PATH=none BOX64_NOBANNER=1 \
  BOX64_LD_LIBRARY_PATH="/mnt/x86root/usr/lib/x86_64-linux-gnu:/mnt/x86root/lib/x86_64-linux-gnu:/opt/mgs-x86/wine/lib:/opt/mgs-x86/wine/lib/wine/x86_64-unix" \
  /opt/mgs-stage3/bin/box64 /opt/mgs-x86/wine/bin/wine /opt/mgs-x86/tests/d3d11_tri.exe --seconds 10

# FEX-Emu
WINEPREFIX=/var/tmp/mgs-prefix WINEARCH=win64 WINEDEBUG=-all \
  WINEDLLOVERRIDES="mscoree,mshtml,winemenubuilder.exe=d;d3d9,d3d10core,d3d11,dxgi,d3d12,d3d12core=n,b" \
  DXVK_LOG_LEVEL=warn DXVK_LOG_PATH=none \
  /opt/mgs-stage3/bin/FEXInterpreter /opt/mgs-x86/wine/bin/wine /opt/mgs-x86/tests/d3d11_tri.exe --seconds 10
```

---

## 4. 可复现构建流程（在 x86_64 构建机 Docker 容器内）

所有构建均在独立容器 `mgs-host-x86:trixie`（由 `Dockerfile.x86` 生成）内完成，不修改 `x86_64-build-host` 宿主 `apt` 或 `/etc/exports`，压缩并行度限制为 `-T3`：

```bash
# 1) 构建工具容器
docker build -t mgs-host-x86:trixie -f Dockerfile.x86 .

# 2) 拉取上游 Wine / DXVK / vkd3d-proton 固定版本
./fetch_upstreams.sh work/dl

# 3) 构建 x86-64 运行时 EROFS（lz4hc + zstd）与 FEX dev sysroot
docker run --rm --privileged -v "$PWD:/x86" -w /x86 mgs-host-x86:trixie ./build_rootfs.sh

# 4) 交叉编译 D3D9/D3D11/D3D12 测试程序（tests/tri_{vs,ps}_dxbc.h 已入库；如需从 HLSL 重编可用 gen_shaders.sh）
docker run --rm -v "$PWD:/x86" -w /x86 mgs-host-x86:trixie ./build_tests.sh

# 5) 提取 vkd3d-proton v3.2 必需/可选 Vulkan 扩展清单（先检出对应 tag 源码；默认版本也可直接复用仓库内已提交的 vkd3d_required_exts.json）
[ -d work/vkd3d-proton ] || git clone --depth 1 --branch v3.2 https://github.com/HansKristian-Work/vkd3d-proton.git work/vkd3d-proton
python3 gen_vkd3d_required_exts.py work/vkd3d-proton v3.2 > out/vkd3d_required_exts.json
python3 -m json.tool out/vkd3d_required_exts.json > /dev/null

# 6) 打包 wine-dxvk-vkd3d-x86_64.tar.zst
docker run --rm -v "$PWD:/x86" -w /x86 mgs-host-x86:trixie ./package_wine.sh

# 7) 在 x86-64 + Xvfb + lavapipe 上执行端到端回归（ldd 审计 + prefix + d3d9/11/12 + probe）
./validate_on_x86.sh
```

---

## 5. 已完成的验证与已知限制

### 5.1 已验证项（x86-64 容器回归 + RK3588 真机实测）

1. **未修改 EROFS rootfs `ldd` 审计**：`wine`、`wineserver` 及全部核心 Unix 库（`ntdll.so`、`win32u.so`、`winex11.so`、`winewayland.so`、`winevulkan.so`、`opengl32.so`、`winepulse.so`、`winealsa.so`、`dwrite.so`、`bcrypt.so`、`crypt32.so`、`ws2_32.so`）在纯 `fex-rootfs-x86_64.erofs` 内零缺失依赖（此前初版审计发现 `winewayland.so` 缺 `libxkbregistry.so.0`，已补入 `libxkbregistry0` 并重新打包通过）。
2. **Xvfb + lavapipe 端到端闭环**：`setup_prefix.sh` 正常建库并写入 `DllOverrides`；`run_demo.sh` 驱动三个测试 exe 均正常退出 0 并输出通过 `python3 -m json.tool` 校验的单行 JSON：
   - `d3d9`（DXVK v3.2.1）：`exit=0`，确认经过 `winevulkan.dll` + DXVK 3.2.1。
   - `d3d11`（DXVK v3.2.1）：`exit=0`，`feature_level="0xb100"`（11_1）。
   - `d3d12`（vkd3d-proton v3.2）：`exit=0`，逐级探测 `12_2/12_1/12_0 -> 11_1` 成功，`shader_model="6_0"`，`resource_binding_tier=3`，完成 flip-model swapchain 清屏循环。
3. **`vkd3d_vk_ext_probe.sh`**：在 lavapipe（Vulkan 1.4.305，153 扩展）上退出码 0，`missing=[]`，JSON 格式合法；要求项全部精确回溯至 `vkd3d-proton v3.2`（`16ff748`）`libs/vkd3d/device.c`（L2591、L2597、L2612、L2714、L2721、L2727、L2736、L2742、L2749）与 `include/vkd3d.h:53`（`VK_API_VERSION_1_3`）。

### 5.2 已知限制

1. **RK3588 真机实测边界（详见 [仓库根目录 README](../../README.md) 第 4 节）**：`Mali-G610 MC4`（PanVK 1.4.363 / Mesa 26.3.3）共暴露 185 项扩展，但因缺少 `fillModeNonSolid` 被 DXVK v3.2.1 跳过；`vkd3d_vk_ext_probe.sh` 静态比对 `vkd3d-proton v3.2` 发现 5 项强制能力缺失（设备扩展 `VK_EXT_transform_feedback`、依赖该扩展的特性 `transformFeedback` 与属性 `transformFeedbackQueries`，以及 `VK_EXT_robustness2` 下返回 `false` 的 `robustBufferAccess2` 与 `robustImageAccess2`），而本次运行 `d3d12_probe.exe` 时是在 `D3D12CreateDevice` 内部（`vkd3d-proton:d3d12_get_adapter`）调用包内 DXVK `dxgi.dll` 创建 DXGI 工厂即返回 `hr 0x80004005`（未走到 `vkd3d-proton` 自身的物理设备能力检查）。切回 Wine 11.0 原生 WineD3D 后，Box64 实跑 `d3d9_tri.exe` 达到 Vulkan `1,841.16 fps` / OpenGL `2,541.11 fps`；FEX-Emu 搭配 53.1 MiB 精简 EROFS 则因缺少完整桌面窗口依赖初始化失败。
2. **纯 64 位 Wine（不含 32 位 / WoW64）**：为适配 4 GiB RAM / 32 GiB eMMC，已裁掉 `i386-unix` 与 `i386-windows`；首次 `wineboot -u` 报 `failed to start C:\windows\syswow64\rundll32.exe` 属预期现象，不影响 64 位应用运行，但本包无法直接运行 32 位 Windows 程序。
3. **DXVK D3D9 厂商伪装**：DXVK D3D9 检测到非 NVIDIA/AMD/Intel 的 PCI Vendor ID（包括 lavapipe `0x10005` 及 ARM Mali `0x13b5`）时，默认向应用报告 `AMD Radeon RX 6700 XT`，因此 `d3d9_tri.exe` 输出中的 `adapter` 字段在 PanVK 上也会显示伪装名，不代表未走 PanVK（可加 `DXVK_LOG_LEVEL=info` 核对真实 Vulkan 设备名）。
4. **外围冷门 Wine 模块未预装依赖**：`sane`、`gphoto2`、`capi20`、`pcsclite`、`pcap`、`gstreamer`、`ffmpeg/libav`、`OpenCL` 等非图形/非游戏外设库未打入最小 rootfs，以将压缩体积控制在 ~53 MiB（lz4hc）/ ~40 MiB（zstd）。
5. **HLSL 离线编译方式**：Debian trixie 的 `vkd3d-compiler` 未启用 HLSL 前端（仅支持 `dxbc-tpf`），因此 `d3d11_tri.exe` 的着色器通过 `tests/hlsl2dxbc.cpp`（调用 Wine 内置 `d3dcompiler_47.dll`）预编译为 SM4.0 DXBC 并固化到 `tests/tri_{vs,ps}_dxbc.h`。
