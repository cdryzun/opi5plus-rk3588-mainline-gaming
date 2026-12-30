# Third-Party Notices & Legal Boundaries

This repository contains mainline Linux `7.0.14` panel/DTS/DSI2 patches, reproducible Debian trixie cross-compilation Dockerfiles and scripts, sanitized rootfs overlay templates, and original Vulkan / Direct3D microbenchmarks for the **Orange Pi 5 Plus (RK3588)**.

No commercial game ROMs, Quake Shareware `.pak` data, `pspautotests` binaries, or private/bench SSH keys are stored in this repository or distributed in its GitHub Releases. The optional out-of-the-box full eMMC image (`opi5p-rk3588-mainline-7.0.14-gaming-full.img.zst`) redistributes Debian trixie ARM64 packages, GPL-3.0+/CC `SuperTuxKart 1.5`, open-source Mesa/Stage 1/Stage 3 components, and redistributable Arm Mali CSF (`arm/mali/arch10.8/mali_csffw.bin`) and Realtek (`rtw89`, `rtl_bt`, `rtl_nic`) firmware blobs together with their official `linux-firmware` license texts under `/usr/share/doc/linux-firmware/` and `/usr/share/doc/firmware-realtek/copyright`.

## Upstream Open-Source Projects & Boot Blobs

| Project | Repository / Source | Pinned Version / Commit | License |
| :--- | :--- | :--- | :--- |
| Linux Kernel | `https://cdn.kernel.org/pub/linux/kernel/v7.x/` | `7.0.14` | GPL-2.0-only |
| U-Boot | `https://github.com/u-boot/u-boot` | `v2026.10` | GPL-2.0-or-later |
| Rockchip `rkbin` | `https://github.com/rockchip-linux/rkbin` | `3e288fe814e059dd06833495f845cab04ac20a5c` (`rk3588_bl31_v1.56.elf`, `rk3588_ddr_lp4_2112MHz_lp5_2400MHz_v1.24.bin`) | Redistributable Rockchip binary license (embedded in `u-boot-v2026.10-opi5p-rockchip.bin` release asset) |
| Linux Firmware | `https://git.kernel.org/pub/scm/linux/kernel/git/firmware/linux-firmware.git` | `20261215` (mali CSF + Realtek blobs redistributed inside full image with `LICENCE.mali-csffw-vpu` & `LICENCE.rtlwifi-firmware.txt`) | Redistributable vendor firmware licenses (`LicenseRef-LICENCE.mali-csffw-vpu`, `LICENCE.rtlwifi-firmware.txt`) |
| Mesa 3D (`panfrost`, `panvk`, `zink`) | `https://gitlab.freedesktop.org/mesa/mesa` | `26.3.3` | MIT |
| `vkmark` | `https://github.com/vkmark/vkmark` | Master cross-built in `stage1/` | LGPL-2.1-or-later |
| `glmark2` | `https://github.com/glmark2/glmark2` | Master cross-built in `stage1/` | GPL-3.0-or-later |
| `vkQuake` | `https://github.com/Novum/vkQuake` | `1.38.0` | GPL-2.0-or-later |
| `SuperTuxKart` | `https://github.com/supertuxkart/stk-code` | `1.5` | GPL-3.0-or-later (assets CC-BY-SA / CC0 / GPL) |
| `PPSSPP` (`PPSSPPHeadless`) | `https://github.com/hrydgard/ppsspp` | `v2.0.2` | GPL-2.0-or-later |
| `Gamescope` | `https://github.com/ValveSoftware/gamescope` | `3.17.4` (`ee46987d226466de216288d63e1c2b6730493863`) | BSD-2-Clause |
| `Wayland` | `https://gitlab.freedesktop.org/wayland/wayland` | `1.24.0` | MIT |
| `Box64` | `https://github.com/ptitSeb/box64` | `v0.4.4` (`2f130fab1d6e1a4ee8a71dc60cfdfcc839ad192a`) | MIT |
| `FEX-Emu` | `https://github.com/FEX-Emu/FEX` | `FEX-2612.1` (`89de358992ff7d14a789010f320d067866d9697d`) | MIT |
| `Wine` | `https://github.com/Kron4ek/Wine-Builds` | `11.0` (`wine-11.0-amd64.tar.xz`) | LGPL-2.1-or-later |
| `DXVK` | `https://github.com/doitsujin/dxvk` | `v3.2.1` | zlib |
| `vkd3d-proton` | `https://github.com/HansKristian-Work/vkd3d-proton` | `v3.2` (`16ff748bd71a8662ac993fdf66f79370357608c4`) | LGPL-2.1-or-later |
