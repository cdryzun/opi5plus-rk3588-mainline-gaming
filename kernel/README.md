# Orange Pi 5 Plus Mainline Linux Kernel & Base Image

Reproducible build assets for the Orange Pi 5 Plus (RK3588, 4 GB RAM, 32 GB eMMC) mainline Linux `7.0.14` base image (`<= 4 GiB` raw, Debian trixie arm64).

## Contents

- `../docker/Dockerfile`: Debian trixie cross-build container (`opi5p-mainline-builder:trixie`).
- `panel-wks55fhd001.c`: Mainline port of the WKS55FHD001-WCT (1080x1920 HX8399) MIPI-DSI panel driver using `devm_drm_panel_alloc()` and `mipi_dsi_multi_context`.
- `opi5plus-wks55-gt911.dtsi.snippet`: Board DTS additions for `rk3588-orangepi-5-plus.dts` (`VP2 -> DSI1 -> DCPHY1 -> WKS55FHD001` with `DCLK_VOP2_SRC -> PLL_V0PLL` 136 MHz and `CLK_DSIHOST1 -> PLL_CPLL` 300 MHz, `pwm2` muxed to `GPIO4_PC2` backlight, `I2C7@0x14` Goodix GT911 touch alongside existing `es8388@11`).
- `opi5p-mainline.config`: Kernel Kconfig fragment merged onto `arm64 defconfig` (Panthor, Rockchip VOP2 + DW MIPI DSI2, WKS55FHD001 built-in, Goodix GT911 built-in, `rkvdec` VDPU381 `=m`, EROFS with LZMA/DEFLATE/ZSTD, ZRAM with ZSTD, dual RTL8125B `r8169`, RTL8852BE `rtw89_8852be`, USB BT `btusb` + `btrtl`, TSADC thermal).
- `../patches/linux/*.patch`: `git format-patch` series generated against pristine Linux `7.0.14`.
- `../rootfs/`: Sanitized `authorized_keys.example` (copy to gitignored `authorized_keys` or pass `AUTHORIZED_KEYS_FILE`) and systemd/Weston/zram/growroot overlay.
- `../scripts/`: `fetch_sources.sh`, `gen_patches.sh`, `build_kernel.sh`, `build_uboot.sh`, `build_rootfs.sh`, `build_image.sh`, `in_builder.sh`, `build_all.sh`.

## Build

Run on the `x86_64-build-host` build server (all compilation runs inside `opi5p-mainline-builder:trixie`):

```bash
HOST_WORK=/path/to/work/opi5p-mainline-gaming bash scripts/build_all.sh
```

Outputs land in `$HOST_WORK/artifacts/`:
- `opi5p-mainline-base.img` (3.50 GiB raw eMMC image, GPT, U-Boot `v2026.10` at LBA 64, ext4 rootfs at LBA 32768)
- `opi5p-mainline-base.img.zst`
- `opi5p-mainline-base.sha256`
- `opi5p-mainline-base.manifest`
