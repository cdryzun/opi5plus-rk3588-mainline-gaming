# Stage 3：Gamescope + Box64 + FEX-Emu（EROFS）+ Wine/DXVK/vkd3d-proton 交付说明

本目录包含 Orange Pi 5 Plus（RK3588，4 GiB RAM / 32 GiB eMMC，主线 Linux 7.0 + Debian trixie arm64）Stage 3 转译与合成层的全部可复现构建脚本、交叉编译工具链配置、x86-64 测试程序与板端无人值守压测总控脚本。

- 组件版本、源码 Commit 与完整编译选项见 [VERSIONS.md](VERSIONS.md)。
- x86-64 侧 EROFS RootFS、Wine/DXVK/vkd3d-proton 裁剪与 D3D9/D3D11/D3D12 测试程序细节见 [x86/README.md](x86/README.md)。

---

## 0. 分发产物与体积预算（适配 4 GiB RAM / 32 GiB eMMC）

所有板端所需文件统一发布到 `<build-host>:<work-dir>/http_share/`（`http://198.51.100.10:18888/`），并追加校验记录到 `SHA256SUMS`：

| 文件名 | 内容与安装位置 | 压缩 / 镜像体积 | 板端 eMMC 占用 |
| :--- | :--- | :--- | :--- |
| `stage3-gamescope-box64-fex-arm64.tar.zst` | `/opt/mgs-stage3`（Gamescope 3.17.4、Box64 v0.4.4、FEX-Emu FEX-2612.1 + 64 位 Host/Guest Thunks、libwayland 1.24.0、总控脚本） | ~12 MiB | ~57 MiB |
| `stage3-gamescope-box64-fex-arm64.deps` | 板端 Debian trixie arm64 运行时依赖包清单（39 包） | < 1 KiB | 视已装系统包 |
| `fex-rootfs-x86_64.erofs` | 只读压缩 Debian trixie amd64 客体 RootFS（默认 `lz4hc,9`，严禁板端解压） | 53.1 MiB | 53.1 MiB（原地 loop 挂载） |
| `fex-rootfs-x86_64.zstd.erofs` | 同内容高压缩版（`zstd,level=15`，可选替代，需内核 `CONFIG_EROFS_FS_ZIP_ZSTD=y`） | 40.4 MiB | 40.4 MiB（原地 loop 挂载） |
| `wine-dxvk-vkd3d-x86_64.tar.zst` | `/opt/mgs-x86`（纯 64 位 Wine 11.0 + DXVK v3.2.1 + vkd3d-proton v3.2 + D3D9/11/12 测试 exe + `vkd3d_vk_ext_probe.sh`） | 49.8 MiB | ~308 MiB |

板端全部部署完毕总占用约 **420 MiB**（未含两个 Wine Prefix 约 ~160 MiB），严格控制以契合 32 GiB eMMC 与运行前 `df -h / >= 5 GiB` 门禁。

---

## 1. 关键架构决策

1. **Gamescope 禁用 DRM 后端（实测 Wayland 无鼠标受限，Headless FSR 通过）**：受上游 Valve Gamescope Issue #2070 影响，RK3588 等双设备（Display/GPU 分离）DRM 平台在 Gamescope DRM 后端存在兼容性问题，构建时直接 `-Ddrm_backend=disabled`。真机实测显示：在无实体鼠标指针的 Weston 环境下 `--backend wayland` 会报 `xdg_backend: Couldn't create Wayland input objects` 退出，且交叉编译路径依赖 `/sysroot -> /` 软链；建软链后以 `--backend headless -w 1280 -h 720 -W 1920 -H 1080 -F fsr -- <app>` 实测通过（`vkcube 600` 帧 `57.53 fps`，峰值 `53.1 MiB`）。
2. **Box64 vs FEX-Emu 的 Vulkan 通路**：
   - **Box64**：通过内置 `wrappedvulkan` 将 x86-64 `winevulkan.so` 的 Vulkan 调用直接桥接到宿主 ARM64 `libvulkan.so.1`（PanVK），零 thunk 配置成本；配合挂载后的 `/mnt/x86root/usr/lib/x86_64-linux-gnu` 提供非 wrapped 运行库。
   - **FEX-Emu**：x86-64 侧无 PanVK ICD，因此本构建完整启用了 `-DBUILD_THUNKS=ON -DENABLE_CLANG_THUNKS=ON`（64 位 `libvulkan-host.so` / `libvulkan-guest.so`、`libwayland-client-{host,guest}.so` 等）。运行时 FEX 按 `ThunksDB.json` 将宿主侧 `/opt/mgs-stage3/share/fex-emu/GuestThunks/libvulkan-guest.so` 虚拟 overlay 至客体 `/usr/lib/x86_64-linux-gnu/libvulkan.so.1`，直通 ARM64 PanVK。
   - 兼容软链：FEX 2612 默认主二进制名为 `FEX`，打包时自动创建 `/opt/mgs-stage3/bin/FEXInterpreter -> FEX`。
3. **EROFS 原生只读挂载（严禁解压散碎 RootFS）**：利用主线 7.0 内核内置 `CONFIG_EROFS_FS=y`（含 LZ4/ZSTD），直接 `mount -t erofs -o ro,loop` 挂载到 `/mnt/x86root`，并在 FEX `Config.json` 中把 `RootFS` 指向目录 `/mnt/x86root`（避免 FUSE `erofsfuse` 额外开销与内存占用）。

---

## 2. 板端安装与运行步骤

```bash
# 1) 拉取并校验（以 x86_64 构建机 HTTP 分发为例）
mkdir -p /var/lib/mgs && cd /var/lib/mgs
curl -fsSLO http://198.51.100.10:18888/stage3-gamescope-box64-fex-arm64.tar.zst \
  -O http://198.51.100.10:18888/stage3-gamescope-box64-fex-arm64.deps \
  -O http://198.51.100.10:18888/fex-rootfs-x86_64.erofs \
  -O http://198.51.100.10:18888/wine-dxvk-vkd3d-x86_64.tar.zst \
  -O http://198.51.100.10:18888/SHA256SUMS
grep -E '(stage3-gamescope|fex-rootfs-x86_64\.erofs|wine-dxvk-vkd3d)' SHA256SUMS | sha256sum -c -

# 2) 安装运行时依赖并解压 ARM64 套件与 x86-64 Wine 套件（不解压 EROFS）
apt-get update && apt-get install -y --no-install-recommends $(cat stage3-gamescope-box64-fex-arm64.deps)
tar --zstd -xf stage3-gamescope-box64-fex-arm64.tar.zst -C /
tar --zstd -xf wine-dxvk-vkd3d-x86_64.tar.zst -C /opt

# 3) 只读 loop 挂载 EROFS RootFS（run_stage3_translation.sh 也会在未挂载时自动执行）
mkdir -p /mnt/x86root
mount -t erofs -o ro,loop /var/lib/mgs/fex-rootfs-x86_64.erofs /mnt/x86root
```

### 手动使用 FEX-Emu 的 `Config.json` 示例（`~/.fex-emu/Config.json`）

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

### 无人值守压测总控脚本

```bash
# 使用 Stage 0 底座自带的 Weston（/run/user/1000/wayland-0）
export XDG_RUNTIME_DIR=/run/user/1000 WAYLAND_DISPLAY=wayland-0
/opt/mgs-stage3/bin/run_stage3_translation.sh \
  --outdir /var/log/mgs-stage3/run1 \
  --seconds 30 \
  --gs-total 1800
```

脚本行为要点：
- **前置门禁**：断言 `df -h / >= 5 GiB`（不足则退出码 `2` 并写 `stage3_results.json`）。
- **环境加载**：`source /opt/mesa-main/mesa-env.sh on`，并在临时目录生成隔离的 `FEX_APP_CONFIG_LOCATION` `Config.json`（不污染 `~/.fex-emu`）。
- **执行顺序**：`gamescope_native`（720p→1080p FSR 跑原生 `vkcube`/`glmark2`）→ `prefix_box64` → `prefix_fex` → `box64_d3d9` → `box64_d3d11` → `fex_d3d9` → `fex_d3d11` → `vkext_probe`（`vkd3d_vk_ext_probe.sh` 采集 PanVK 缺失扩展 JSON）→ `box64_d3d12` → `fex_d3d12`。其中 Box64/FEX D3D9/D3D11 先跑 `Gamescope --backend wayland`（Xwayland/X11），失败且无 FPS 时自动补跑一次 Wine 原生 Wayland 直出对照（`*_direct`）。
- **容错与止损**：所有涉及 Gamescope 的项目共享 `--gs-total 1800`（30 分钟）总止损倒计时，超时自动终止并跳过后续 Gamescope 项；每项独立 `timeout`，单项失败不中断总流程。
- **采集输出**：`stage3_results.json`（含每项 exit code、duration、FPS、峰值 RSS、最低可用内存、`pswpin`/`pswpout` 差值、zram 增量、dmesg OOM 计数、温度）、`vkd3d_ext_probe.json`、`run.log`、`logs/*`、`mem_*.csv`、`dmesg_{before,after,new_interesting}.txt`。

---

## 3. 在 x86_64 构建机 上复现构建

```bash
# 1) 派生构建宿主镜像（含 clang-19 / lld-19 / hwdata）与 arm64 sysroot
docker build -t mgs-host-emu:trixie -f Dockerfile.host-emu .
bash scripts/build_sysroot_gs_emu.sh
bash scripts/sysroot_clang_stub.sh

# 2) 在派生 sysroot 上覆盖构建 wayland 1.24.0 与 xwayland.pc 桩（WORK 指向你的工作目录）
WORK=/path/to/work/opi5p-mainline-gaming
docker run --rm -v "$WORK:$WORK" \
  -v "$WORK/gamestack/sysroot-gs-emu:/sysroot" \
  -e SYSROOT=/sysroot -e ROOT="$WORK" \
  mgs-host-emu:trixie bash "$WORK/gamestack/stage3/scripts/build_wayland_deps.sh"

# 3) 构建 x86-64 EROFS RootFS、FEX devroot 与 Wine/DXVK/vkd3d 包（详见 x86/README.md）
# 4) 依次构建 Box64、Gamescope、FEX-Emu（含 64 位 Thunks）并打包
SYSROOT_DIR=/nonexistent JOBS=4 builder/run_in_builder.sh bash stage3/scripts/build_box64.sh
JOBS=4 stage3/scripts/run_in_emu.sh bash stage3/scripts/build_gamescope.sh
JOBS=4 stage3/scripts/run_in_emu.sh bash stage3/scripts/build_fex.sh
stage3/scripts/run_in_emu.sh bash stage3/scripts/package_stage3.sh
```

---

## 4. 验证边界与已知限制

- **已验证（交叉构建冒烟 + RK3588 真机实测，详见 [仓库根目录 README](../README.md) 第 4 节）**：
  - `ld-linux-aarch64.so.1 --list` 对全部 17 个 ARM64 二进制与 HostThunk `.so` 零缺库；
  - `qemu-aarch64-static` 实测 `box64 --version`（v0.4.4）、`gamescope --help`（3.17.4+）、`FEXGetConfig --help` 正常输出；
  - `run_stage3_translation.sh` 与全部构建/打包脚本通过 `bash -n` 与 `shellcheck -S warning` 零告警；
  - RK3588 真机实测：`fex-rootfs-x86_64.erofs` loop 挂载正常；双前缀初始化通过（Box64 `27 s` / FEX `33 s`）；Gamescope `--backend headless` FSR `57.53 fps`；Box64 + WineD3D `d3d9_tri.exe` 30 s 实跑 Vulkan `1,841.16 fps` / OpenGL `2,541.11 fps`。
- **真机实测边界与已知限制**：
  1. **PanVK 驱动与精简 EROFS 边界**：DXVK v3.2.1 因 Valhall PanVK 缺 `fillModeNonSolid` 跳过 `Mali-G610 MC4`；vkd3d-proton v3.2 缺失 5 项强制依赖（`VK_EXT_transform_feedback`、`transformFeedback`、`transformFeedbackQueries`、`robustBufferAccess2`、`robustImageAccess2`）；FEX-Emu 在 53.1 MiB 精简 EROFS 下 WineD3D 设备初始化失败，需完整 x86 桌面 RootFS；Gamescope 无实体鼠标 Weston 需 `--backend headless` 并建 `/sysroot -> /` 软链。
  2. **纯 64 位 Wine**：未含 32 位 / WoW64 与 32 位 FEX Thunks，无法运行 32 位 Windows 程序。
  3. **不含 Qt GUI `FEXConfig`**：板端仅用 JSON 配置文件或 `FEXGetConfig`。
  4. **Gamescope WSI 层与 Wayland 1.24**：需 `source /opt/mgs-stage3/bin/mgs-stage3-env.sh` 或经 `run_stage3_translation.sh` 启动，确保 `LD_LIBRARY_PATH` / `VK_ADD_IMPLICIT_LAYER_PATH` 生效；如板端系统库与自带 `libwayland 1.24.0` 混用，请以 `gamescope` 内置 `RUNPATH` 为准，勿覆盖 `/usr/lib/aarch64-linux-gnu`。
  5. **`dmesg` OOM 采集权限**：`run_stage3_translation.sh` 建议以 `root` 运行（同时满足 `mount -t erofs -o ro,loop` 与 `dmesg` 权限）。
