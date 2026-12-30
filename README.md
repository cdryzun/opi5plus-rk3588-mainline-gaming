# Orange Pi 5 Plus (RK3588) Mainline Linux 7.0 & Open-Source Gaming GPU Kit

Reproducible mainline **Linux `7.0.14`** + **U-Boot `v2026.10`** + **Mesa `26.3.3`** (`Panthor 1.7.0` / `Panfrost` / `PanVK 1.4.363` / `Zink`) bring-up and gaming GPU benchmark kit for the **Orange Pi 5 Plus (RK3588, 4 GB RAM, 32 GB eMMC)** with the **WKS55FHD001 5.5-inch 1080x1920 MIPI-DSI1 panel** and **Goodix GT911** touchscreen, completely free of downstream Rockchip 6.1 BSP kernels and closed-source `libmali`.

Prebuilt hardware-verified binaries — including a **single-file out-of-the-box full eMMC image** (`opi5p-rk3588-mainline-7.0.14-gaming-full.img.zst`, `1.15 GiB` compressed / `4.0 GiB` raw, auto-expands to 32 GB eMMC on first boot) as well as modular U-Boot, Linux `7.0.14`, Mesa `26.3.3`, and Stage 1 packages — are published in the [`v1.0.0` GitHub Release](https://github.com/cdryzun/opi5plus-rk3588-mainline-gaming/releases/tag/v1.0.0).

## Key Engineering Fixes Included

1. **Mainline WKS55FHD001 Panel Driver (`patches/linux/0001-*.patch`)**: Ported the HX8399 1080x1920 MIPI-DSI panel driver to Linux 7.0's `devm_drm_panel_alloc()` and `mipi_dsi_multi_context`, sending all 16 init sequences during `.prepare()` (DSI command mode) so entering video mode never blanks the panel.
2. **RK3588 `SPLL` Half-Rate Clock Fix (`patches/linux/0002-*.patch` & `0003-*.patch`)**: Under mainline U-Boot + `rkbin` BL31, `SPLL` runs at `351 MHz` while the Linux clock tree assumes `702 MHz`, halving `CLK_DSIHOST1` to `175.5 MHz` and starving the MIPI HS lanes (`18.0%` duty cycle, black screen with zero dmesg errors). Re-parenting `CLK_DSIHOST1` to `PLL_CPLL` (`1500 MHz / 5 = 300 MHz`) and `DCLK_VOP2_SRC` to `PLL_V0PLL` (`136 MHz`) restores `92.4%` HS lane duty cycle and cold-boots directly to Weston on the 5.5" panel.
3. **VOP2 270-Degree AFBC Hardware Overlay Workaround**: On `transform=rotate-270`, Weston 14.0.2 promotes fullscreen AFBC surfaces onto RK3588 VOP2 `Cluster3-win0`, causing washed-out/inverted output. Setting `WESTON_FORCE_RENDERER=1` in `weston-panel.service` keeps fullscreen output on Panfrost GL composition with accurate color and orientation.
4. **4 GB RAM Survival Tuning**: Configures a 2 GiB `zstd` `zram0` device (no eMMC swapfile) and mounts x86-64 translation libraries from a single `53.1 MiB` read-only kernel `EROFS` image (`mkfs.erofs -zlz4hc,9`) instead of unpacking gigabytes of small files onto eMMC.

## Repository Layout

- `patches/linux/`: 3 clean `git format-patch` series against pristine Linux `7.0.14` (`panel-wks55fhd001`, `rk3588-orangepi-5-plus.dts` WKS55/GT911/CPLL clocks, `dw-mipi-dsi2` + `phy-rockchip-samsung-dcphy` rate precision).
- `kernel/`: Panel source, DTS snippet, kernel config fragment (`opi5p-mainline.config`), and Stage 0 notes.
- `docker/` & `scripts/`: Debian trixie cross-build container, Stage 0 build scripts (`fetch_sources.sh`, `build_kernel.sh`, `build_uboot.sh`, `build_rootfs.sh`, `build_image.sh`, `build_all.sh`), and the out-of-the-box full image assembler (`build_full_gaming_image.sh`).
- `rootfs/`: Sanitized `authorized_keys.example`, Stage 0 systemd/Weston/zram/growroot overlay (`overlay/`), and the out-of-the-box showcase/OSD/Mesa overlay (`full_overlay/`).
- `builder/` & `mesa/`: Debian trixie ARM64 sysroot and cross-build pipeline for Mesa `26.3.3` (`panfrost`, `panvk`, `zink`) plus runtime toggle (`mesa-env.sh`).
- `stage1/`: Cross-build & on-board runner for `vkmark`, `glmark2`, `vulkaninfo`, and zero-dependency `vk_submit_latency.c` microbenchmark.
- `stage2/`: Cross-build & unattended benchmark runners for `vkQuake 1.38.0`, `SuperTuxKart 1.5`, and `PPSSPPHeadless v2.0.2`.
- `stage3/`: Cross-build & runners for `Gamescope 3.17.4` (`-Ddrm_backend=disabled`), `Box64 v0.4.4`, `FEX-Emu FEX-2612.1`, `x86-64` `EROFS` RootFS builder, `Wine 11.0` + `DXVK v3.2.1` + `vkd3d-proton v3.2`, and original Direct3D probes (`d3d9_tri.cpp`, `d3d11_tri.cpp`, `d3d12_probe.cpp`).
- `SHA256SUMS`: SHA-256 checksums for every tracked file in this repository.

## Hardware-Verified Results (Orange Pi 5 Plus 4 GB, Linux `7.0.14` + Mesa `26.3.3`)

| Stage / Benchmark | Result | Notes & Boundaries |
| :--- | :--- | :--- |
| Cold boot & peripherals | Weston on WKS55 DSI1, `panthor 1.7.0`, `PanVK 1.4.363` (185 device extensions), GT911 touch, dual 2.5GbE, RTL8852BE Wi-Fi, BT 5.2, ES8388 | `rkvdec` 2nd core skipped (no multi-core support yet); OV13855 ISP3 out of scope |
| `vkmark` (`1280x720` Wayland) | **`7037`** (AFBC on) vs `5479` (`PANVK_DEBUG=noafbc`, **`+28.4%`**) | `desktop` scene jumped `2256` -> `6211` (`+175.3%`) |
| `vk_submit_latency` (2,000 iters) | Empty `p50 126.00 us` (`p99 203.30 us`); Compute (16,384 inv) `p50 141.59 us` | Steady `850 MHz` GPU, max `55.5 C` across 7 TSADC zones, zero throttling |
| `glmark2-es2-wayland` (`1280x720`) | Panfrost **`3096`** vs Zink-over-PanVK **`1864`** (`60.2%`) | Desktop GL: `3078` vs `1874` (`60.9%`) |
| `vkQuake 1.38.0` (`1280x720`, `demo1`) | **`125.1 fps`** (`969` frames / `7.7 s`, ~250 MiB RSS) | Requires `autoexec.cfg` override to prevent `quake.rc` `startdemos` loop |
| `SuperTuxKart 1.5` (`1280x720`, 60 s, no VSync) | Vulkan **`147.51 fps`** (`8,558` frames, `276.5 MiB` RSS, exit `0`) vs GLES `128.84 fps` (`409.9 MiB` RSS, exit `139`) | GLES had higher `1% Low` (`80.57` vs `62.88 fps`) |
| `PPSSPPHeadless v2.0.2` (Vulkan) | 4/4 3D demos pass; `smoke` `1/1`; 12 GPU suites `24/45` | `167.0 MiB` peak RSS |
| `Gamescope 3.17.4` (`--backend headless`) | 600 frames `vkcube` in `10.43 s` (**`57.53 fps`**, `53.1 MiB` RSS) | `-w 1280 -h 720 -W 1920 -H 1080 -F fsr`; `--backend wayland` needs physical pointer; DRM disabled per Valve #2070 |
| `Box64 v0.4.4` + `Wine 11.0` WineD3D (`d3d9_tri.exe`, `800x480`, 30 s) | Vulkan (PanVK) **`1,841.16 fps`** (`251.5 MiB` RSS); OpenGL (Panfrost) **`2,541.11 fps`** (`281.6 MiB` RSS) | `53.1 MiB` EROFS x86 rootfs; zero OOM / zero swap |
| `DXVK v3.2.1` & `vkd3d-proton v3.2` boundaries | `DXVK` skips Mali-G610 (missing `fillModeNonSolid`); `vkd3d-proton` static probe reports 5 missing items (`VK_EXT_transform_feedback`, `transformFeedback`, `transformFeedbackQueries`, `robustBufferAccess2=false`, `robustImageAccess2=false`) | `d3d12_probe.exe` fails earlier at DXVK `dxgi.dll` factory creation (`0x80004005`); `FEX-Emu` WineD3D fails device init under the minimal `53.1 MiB` EROFS |

## Quick Start A (Recommended): Single-File Out-of-the-Box Full eMMC Image

Download `opi5p-rk3588-mainline-7.0.14-gaming-full.img.zst` (`1,230,723,173` B / `1.15 GiB` compressed; `4,294,967,296` B / `4.0 GiB` raw) and `SHA256SUMS.release.txt` from [`v1.0.0`](https://github.com/cdryzun/opi5plus-rk3588-mainline-gaming/releases/tag/v1.0.0):

```bash
grep 'opi5p-rk3588-mainline-7.0.14-gaming-full.img.zst' SHA256SUMS.release.txt | sha256sum -c -
zstd -d opi5p-rk3588-mainline-7.0.14-gaming-full.img.zst
test "$(stat -c '%s' opi5p-rk3588-mainline-7.0.14-gaming-full.img)" -eq 4294967296

# Enter RK3588 Maskrom mode (verify only the target board 2207:350b is listed by rkdeveloptool ld).
# Supply your official RK3588 MiniLoader (e.g. rk3588_spl_loader_*.bin from rockchip-linux/rkbin):
rkdeveloptool ld
rkdeveloptool db rk3588_spl_loader_v1.15.113.bin
rkdeveloptool wl 0 opi5p-rk3588-mainline-7.0.14-gaming-full.img
rkdeveloptool rd
```

What happens on first boot:
- `opi5p-growroot.service` expands the root partition automatically to fill your 32 GB eMMC, and `opi5p-ssh-hostkeys.service` generates fresh SSH host keys.
- The 5.5-inch WKS55 MIPI-DSI1 panel lights up into landscape Weston (`WESTON_FORCE_RENDERER=1`) and starts the `1080p` Vulkan `SuperTuxKart 1.5` showcase with the 46px `MangoHud` + `opi5p-osd-sampler.service` live OSD.
- Default login (SSH or UART2 `ttyS2` at `1500000 8N1`): user `orangepi`, password `orangepi` (root password login is locked; please run `passwd` or install your SSH key immediately).
- Interactive bash shells enable `Mesa 26.3.3` (`/opt/mesa-main`) by default, and `/var/lib/mgs/fex-rootfs-x86_64.erofs` is auto-mounted read-only at `/mnt/x86root`.
- To stop or disable the auto-start 3D racing showcase and return to a plain Weston desktop:
  `sudo systemctl disable --now opi5p-game-demo`
- Clean licensing: pre-bundles GPL-3.0+/CC `SuperTuxKart 1.5`, Stage 1 benchmarks, Stage 3 (`Gamescope`, `Box64`, `FEX-Emu`, `Wine 11.0`, `EROFS`, `d3d9_tri.exe`), and official `linux-firmware` license texts (`/usr/share/doc/linux-firmware/LICENCE.mali-csffw-vpu` & `LICENCE.rtlwifi-firmware.txt`); omits `pspautotests` and `pak0.pak`.

## Quick Start B: Modular `v1.0.0` Prebuilt Packages

Download assets from [`v1.0.0`](https://github.com/cdryzun/opi5plus-rk3588-mainline-gaming/releases/tag/v1.0.0) and verify checksums:

```bash
sha256sum -c SHA256SUMS.release.txt
```

1. **U-Boot (`u-boot-v2026.10-opi5p-rockchip.bin`)**: Write at sector `64` (`seek=64`, byte offset `32768`) of your eMMC or SD/TF disk image before the root partition starting at sector `32768` (`16 MiB`).
2. **Kernel, DTB & Modules (`linux-7.0.14-opi5p-kernel-dtb-modules.tar.zst`)**: Extract into a Debian trixie ARM64 root filesystem (`/boot/Image`, `/boot/dtbs/rockchip/rk3588-orangepi-5-plus.dtb`, `/usr/lib/modules/7.0.14-opi5p+`), then install `firmware-misc-nonfree` / `linux-firmware` (`arm/mali/arch10.8/mali_csffw.bin`, `rtw89`, `rtl_bt`, `rtl_nic`).
3. **Mesa `26.3.3` & Stage 1 Benchmark Tools**:

```bash
sudo tar --zstd -xf mesa-main-arm64.tar.zst -C /
sudo tar --zstd -xf stage1-tools-arm64.tar.zst -C /
source /opt/mesa-main/mesa-env.sh on
vulkaninfo --summary
/opt/mgs-stage1/bin/vk_submit_latency --warmup 200 --iterations 2000
```

## Full From-Scratch Build (x86_64 Linux Host + Docker)

1. Copy `rootfs/authorized_keys.example` to `rootfs/authorized_keys` and add your own SSH public key (never commit it).
2. Build Stage 0 (U-Boot `v2026.10` + Linux `7.0.14` + bootable `<= 4 GiB` Debian trixie ARM64 eMMC image):

```bash
HOST_WORK=/var/tmp/opi5p-mainline-gaming bash scripts/build_all.sh
```

3. Build Mesa `26.3.3` and Stage 1 / Stage 2 / Stage 3 suites:
   - Base sysroot & Mesa: `builder/build_images.sh`, `mesa/build_mesa.sh`, `mesa/package_mesa.sh`
   - Stage 1 benchmarks: `stage1/README.md`
   - Stage 2 native ARM64 games: `stage2/README.md`
   - Stage 3 Gamescope / Box64 / FEX-Emu / Wine / EROFS: `stage3/README.md` and `stage3/x86/README.md`
   - Full out-of-the-box eMMC image assembly: `scripts/build_full_gaming_image.sh` (packs Stage 0 base + Mesa + Stage 1/2/3 + `SuperTuxKart 1.5` + `MangoHud` OSD showcase + `full_overlay/` into a sanitized `4.0 GiB` raw / `~1.14 GiB` `.img.zst` image)

## License & Legal

See [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
