#!/usr/bin/env bash
# Regenerate patches/linux/*.patch from kernel/panel-wks55fhd001.c and
# kernel/opi5plus-wks55-gt911.dtsi.snippet against a pristine Linux tree.
set -euo pipefail

WORK=${WORK:-/work}
REPRO=${REPRO:-$WORK/repro}
KVER=${KVER:-7.0.14}
tree=$WORK/build/patchgen-$KVER
g() { git -C "$tree" -c user.name="kernel-dts" -c user.email="kernel-dts@opi5p.local" "$@"; }

rm -rf "$tree"
mkdir -p "$tree"
tar -C "$tree" --strip-components=1 -xf "$WORK/src/linux-$KVER.tar.xz"
g init -q
g add -A
g commit -qm "Linux $KVER"

# 1. Panel driver
cp "$REPRO/kernel/panel-wks55fhd001.c" "$tree/drivers/gpu/drm/panel/panel-wks55fhd001.c"
python3 - "$tree" <<'EOF'
import sys, pathlib
root = pathlib.Path(sys.argv[1]) / "drivers/gpu/drm/panel"
kconfig = root / "Kconfig"
text = kconfig.read_text()
entry = '''config DRM_PANEL_WKS_WKS55FHD001
	tristate "WKS WKS55FHD001-WCT 1080x1920 HX8399 DSI panel"
	depends on OF
	depends on DRM_MIPI_DSI
	depends on BACKLIGHT_CLASS_DEVICE
	help
	  Say Y here to enable support for the WKS55FHD001-WCT 5.5 inch
	  1080x1920 MIPI-DSI video mode panel built around the Himax HX8399
	  controller, as fitted to the Orange Pi 5 Plus HIL bench.

'''
idx = text.rindex("endmenu")
kconfig.write_text(text[:idx] + entry + text[idx:])
mk = root / "Makefile"
mk.write_text(mk.read_text() + "obj-$(CONFIG_DRM_PANEL_WKS_WKS55FHD001) += panel-wks55fhd001.o\n")
EOF
g add -A
g commit -q -F - <<'EOF'
drm/panel: add WKS55FHD001-WCT HX8399 1080x1920 DSI panel driver

Port the Orange Pi 5 Plus out-of-tree 6.1 driver to mainline. The panel
is allocated with devm_drm_panel_alloc() instead of devm_kzalloc() plus
drm_panel_init(), which is required for the refcounted panel lifetime
on 6.18+ and avoids "refcount_t: addition on 0; use-after-free".

The init sequence uses the mipi_dsi_multi_context helpers and the panel
sets prepare_prev_first so the DSI host is in LP-11 before the HX8399
vendor sequence is transmitted.
EOF

# 2. Board DTS
cat "$REPRO/kernel/opi5plus-wks55-gt911.dtsi.snippet" >> "$tree/arch/arm64/boot/dts/rockchip/rk3588-orangepi-5-plus.dts"
g add -A
g commit -q -F - <<'EOF'
arm64: dts: rockchip: orangepi-5-plus: enable WKS55FHD001 DSI1 panel and GT911

Wire the station 2 bench display: VP2 (DCLK_VOP2_SRC -> PLL_V0PLL for
exact 136 MHz) -> DSI1 (CLK_DSIHOST1 reparented to PLL_CPLL at 300 MHz
to avoid U-Boot/BL31 SPLL 351 MHz half-rate mismatch) -> DCPHY1 ->
WKS55FHD001 (enable GPIO1_PD2, reset GPIO2_PC1 active low), pwm-backlight
on pwm2 muxed to GPIO4_PC2 (M2), and the Goodix GT911 touch controller
on I2C7 at 0x14 (INT GPIO2_PB2, RST GPIO2_PB5) next to the existing
ES8388. pwm2 is taken from the green status LED, which is disabled.
EOF

# 3. RK3588 DW-MIPI-DSI2 & Samsung DCPHY timing / drive-strength fixes
git -C "$tree" apply "$REPRO/kernel/rk3588-dsi2-dcphy-fixes.diff"
g add -A
g commit -q -F - <<'EOF'
drm/rockchip: dsi2/dcphy: fix RK3588 lane-rate precision, LPX timing and drive strength

- Preserve exact lane_rate_kbps (906666 kbps instead of 906 Mbps truncation)
  so DSI2 IPI/SYS ratios and horizontal timing registers match hardware.
- Enforce T_LPX >= 60000 ps (60 ns) in dw_mipi_dsi2_phy_get_timing() for
  RK3588 Samsung DCPHY compatibility (matches EDK2/vendor BSP).
- Configure DSI2_PHY_CLK_CFG continuous clock mode before phy_power_on()
  and program IPI timings in bridge_atomic_enable() after panel prepare.
- Use STRENGTH_52_OHM (0x7133) on RK3588 Samsung DCPHY HS drivers.
EOF

rm -f "$REPRO"/patches/linux/*.patch
g format-patch -q -o "$REPRO/patches/linux" HEAD~3
ls -l "$REPRO/patches/linux"
