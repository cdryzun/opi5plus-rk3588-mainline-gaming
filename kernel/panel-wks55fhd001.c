// SPDX-License-Identifier: GPL-2.0+
/*
 * WKS55FHD001-WCT 5.5-inch 1080x1920 MIPI-DSI panel (Himax HX8399 controller).
 *
 * Mainline port of the Orange Pi 5 Plus out-of-tree 6.1 driver. The panel
 * object is allocated with devm_drm_panel_alloc() so that its lifetime is
 * managed by the DRM panel refcount; the legacy devm_kzalloc() plus
 * drm_panel_init() pattern triggers "refcount_t: addition on 0" on 6.18+.
 *
 * Datasheet section 7 input timing:
 *   1080x1920 @ ~60 Hz, DCLK 136 MHz, HFP 45 HSW 45 HBP 5,
 *   VFP 9 VSW 4 VBP 3, active area 68 x 121 mm, 4 data lanes RGB888.
 */

#include <linux/delay.h>
#include <linux/gpio/consumer.h>
#include <linux/mod_devicetable.h>
#include <linux/module.h>

#include <drm/drm_mipi_dsi.h>
#include <drm/drm_modes.h>
#include <drm/drm_panel.h>
#include <drm/drm_probe_helper.h>
#include <video/mipi_display.h>

struct wks55fhd001 {
	struct drm_panel panel;
	struct mipi_dsi_device *dsi;
	struct gpio_desc *reset;
	struct gpio_desc *enable;
};

struct wks55fhd001_cmd {
	u8 wait_ms;
	u8 len;
	const u8 *data;
};

#define WKS_CMD(_wait, ...) {						\
	.wait_ms = (_wait),						\
	.len = sizeof((const u8[]){ __VA_ARGS__ }),			\
	.data = (const u8[]){ __VA_ARGS__ },				\
}

/* HX8399 vendor init sequence, all packets are DCS writes. */
static const struct wks55fhd001_cmd wks55fhd001_init_cmds[] = {
	WKS_CMD(0, 0xB9, 0xFF, 0x83, 0x99),
	WKS_CMD(0, 0xBA, 0x43),
	WKS_CMD(0, 0xD2, 0x44),
	WKS_CMD(0, 0xB1, 0x00, 0x7C, 0x34, 0x34, 0x44, 0x09, 0x22, 0x22,
		0x71, 0xF1, 0xB2, 0x4A),
	WKS_CMD(0, 0xB2, 0x00, 0x80, 0x00, 0x7F, 0x05, 0x07, 0x23, 0x4D,
		0x21, 0x01),
	WKS_CMD(0, 0xB4, 0x00, 0xFF, 0x02, 0x40, 0x02, 0x40, 0x00, 0x00,
		0x06, 0x00, 0x01, 0x02, 0x00, 0x0F, 0x01, 0x02, 0x05, 0x20,
		0x00, 0x04, 0x44, 0x02, 0x40, 0x02, 0x40, 0x00, 0x00, 0x06,
		0x00, 0x01, 0x02, 0x00, 0x0F, 0x01, 0x02, 0x05, 0x00, 0x00,
		0x04, 0x44),
	WKS_CMD(5, 0xD3, 0x00, 0x01, 0x00, 0x00, 0x00, 0x06, 0x00, 0x00,
		0x10, 0x04, 0x00, 0x04, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
		0x00, 0x00, 0x00, 0x00, 0x01, 0x05, 0x05, 0x07, 0x00, 0x00,
		0x00, 0x05, 0x08),
	WKS_CMD(5, 0xD5, 0x18, 0x18, 0x19, 0x19, 0x18, 0x18, 0x21, 0x20,
		0x01, 0x00, 0x07, 0x06, 0x05, 0x04, 0x03, 0x02, 0x18, 0x18,
		0x18, 0x18, 0x18, 0x18, 0x30, 0x30, 0x31, 0x31, 0x32, 0x32,
		0x18, 0x18, 0x18, 0x18),
	WKS_CMD(5, 0xD6, 0x18, 0x18, 0x19, 0x19, 0x40, 0x40, 0x20, 0x21,
		0x06, 0x07, 0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x40, 0x40,
		0x40, 0x40, 0x40, 0x40, 0x30, 0x30, 0x31, 0x31, 0x32, 0x32,
		0x40, 0x40, 0x40, 0x40),
	WKS_CMD(0, 0xD8, 0xA2, 0xAA, 0x02, 0xA0, 0xA2, 0xA8, 0x02, 0xA0,
		0xB0, 0x00, 0x00, 0x00, 0xB0, 0x00, 0x00, 0x00, 0xB0, 0x00,
		0x00, 0x00, 0xB0, 0x00, 0x00, 0x00, 0xE2, 0xAA, 0x03, 0xF0,
		0xE2, 0xAA, 0x03, 0xF0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
		0x00, 0x00, 0xE2, 0xAA, 0x03, 0xF0, 0xE2, 0xAA, 0x03, 0xF0),
	WKS_CMD(0, 0xB6, 0x29, 0x29),
	WKS_CMD(0, 0xE0, 0x01, 0x06, 0x06, 0x2A, 0x2F, 0x3E, 0x0F, 0x3A,
		0x05, 0x09, 0x0F, 0x13, 0x15, 0x14, 0x15, 0x12, 0x18, 0x07,
		0x16, 0x07, 0x14, 0x01, 0x06, 0x06, 0x2A, 0x2F, 0x3E, 0x0F,
		0x3A, 0x05, 0x09, 0x0F, 0x13, 0x15, 0x14, 0x15, 0x12, 0x18,
		0x07, 0x16, 0x07, 0x14),
	WKS_CMD(0, MIPI_DCS_ENTER_INVERT_MODE),
	WKS_CMD(0, MIPI_DCS_SET_ADDRESS_MODE, 0x02),
	WKS_CMD(255, MIPI_DCS_EXIT_SLEEP_MODE),
	WKS_CMD(255, MIPI_DCS_SET_DISPLAY_ON),
};

static inline struct wks55fhd001 *to_wks55fhd001(struct drm_panel *panel)
{
	return container_of(panel, struct wks55fhd001, panel);
}

static int wks55fhd001_prepare(struct drm_panel *panel)
{
	struct wks55fhd001 *ctx = to_wks55fhd001(panel);
	struct mipi_dsi_multi_context dsi_ctx = { .dsi = ctx->dsi };
	unsigned int i;

	gpiod_set_value_cansleep(ctx->enable, 1);
	msleep(25);
	gpiod_set_value_cansleep(ctx->reset, 1);
	msleep(25);
	gpiod_set_value_cansleep(ctx->reset, 0);
	msleep(200);

	for (i = 0; i < ARRAY_SIZE(wks55fhd001_init_cmds); i++) {
		const struct wks55fhd001_cmd *cmd = &wks55fhd001_init_cmds[i];

		mipi_dsi_dcs_write_buffer_multi(&dsi_ctx, cmd->data, cmd->len);
		if (cmd->wait_ms)
			mipi_dsi_msleep(&dsi_ctx, cmd->wait_ms);
	}

	if (dsi_ctx.accum_err) {
		dev_err(&ctx->dsi->dev, "init sequence failed: %d\n",
			dsi_ctx.accum_err);
		gpiod_set_value_cansleep(ctx->reset, 1);
		gpiod_set_value_cansleep(ctx->enable, 0);
	}

	return dsi_ctx.accum_err;
}

static int wks55fhd001_unprepare(struct drm_panel *panel)
{
	struct wks55fhd001 *ctx = to_wks55fhd001(panel);
	struct mipi_dsi_multi_context dsi_ctx = { .dsi = ctx->dsi };

	mipi_dsi_dcs_set_display_off_multi(&dsi_ctx);
	mipi_dsi_dcs_enter_sleep_mode_multi(&dsi_ctx);
	mipi_dsi_msleep(&dsi_ctx, 120);

	gpiod_set_value_cansleep(ctx->reset, 1);
	msleep(20);
	gpiod_set_value_cansleep(ctx->enable, 0);
	msleep(20);

	/* Power is removed regardless of the sleep-in result. */
	return 0;
}

static const struct drm_display_mode wks55fhd001_mode = {
	.clock       = 136000,
	.hdisplay    = 1080,
	.hsync_start = 1080 + 45,
	.hsync_end   = 1080 + 45 + 45,
	.htotal      = 1080 + 45 + 45 + 5,
	.vdisplay    = 1920,
	.vsync_start = 1920 + 9,
	.vsync_end   = 1920 + 9 + 4,
	.vtotal      = 1920 + 9 + 4 + 3,
	.width_mm    = 68,
	.height_mm   = 121,
	.flags       = DRM_MODE_FLAG_PHSYNC | DRM_MODE_FLAG_PVSYNC,
	.type        = DRM_MODE_TYPE_DRIVER | DRM_MODE_TYPE_PREFERRED,
};

static int wks55fhd001_get_modes(struct drm_panel *panel,
				 struct drm_connector *connector)
{
	return drm_connector_helper_get_modes_fixed(connector,
						    &wks55fhd001_mode);
}

/*
 * Do not implement .enable/.disable: SLPOUT (0x11) and DISPON (0x29) are
 * already sent in .prepare() while dw-mipi-dsi2 is in COMMAND_MODE. Issuing
 * any LPM DCS command after dw-mipi-dsi2 enters VIDEO_MODE leaves
 * LPDT_DISPLAY_CMD_EN set in DSI2_DSI_VID_TX_CFG and blanks the display.
 */
static const struct drm_panel_funcs wks55fhd001_funcs = {
	.prepare   = wks55fhd001_prepare,
	.unprepare = wks55fhd001_unprepare,
	.get_modes = wks55fhd001_get_modes,
};

static int wks55fhd001_probe(struct mipi_dsi_device *dsi)
{
	struct device *dev = &dsi->dev;
	struct wks55fhd001 *ctx;
	int ret;

	ctx = devm_drm_panel_alloc(dev, struct wks55fhd001, panel,
				   &wks55fhd001_funcs, DRM_MODE_CONNECTOR_DSI);
	if (IS_ERR(ctx))
		return PTR_ERR(ctx);

	ctx->dsi = dsi;
	mipi_dsi_set_drvdata(dsi, ctx);

	ctx->enable = devm_gpiod_get_optional(dev, "enable", GPIOD_OUT_HIGH);
	if (IS_ERR(ctx->enable))
		return dev_err_probe(dev, PTR_ERR(ctx->enable),
				     "failed to get enable gpio\n");

	ctx->reset = devm_gpiod_get(dev, "reset", GPIOD_OUT_LOW);
	if (IS_ERR(ctx->reset))
		return dev_err_probe(dev, PTR_ERR(ctx->reset),
				     "failed to get reset gpio\n");

	/* The DSI host must be in LP-11 before the init sequence is sent. */
	ctx->panel.prepare_prev_first = true;

	ret = drm_panel_of_backlight(&ctx->panel);
	if (ret)
		return dev_err_probe(dev, ret, "failed to get backlight\n");

	drm_panel_add(&ctx->panel);

	dsi->lanes = 4;
	dsi->format = MIPI_DSI_FMT_RGB888;
	dsi->mode_flags = MIPI_DSI_MODE_VIDEO | MIPI_DSI_MODE_VIDEO_BURST |
			  MIPI_DSI_MODE_LPM;

	ret = mipi_dsi_attach(dsi);
	if (ret < 0) {
		drm_panel_remove(&ctx->panel);
		return dev_err_probe(dev, ret, "failed to attach to DSI host\n");
	}

	dev_info(dev, "WKS55FHD001-WCT 1080x1920 HX8399 panel probed\n");
	return 0;
}

static void wks55fhd001_remove(struct mipi_dsi_device *dsi)
{
	struct wks55fhd001 *ctx = mipi_dsi_get_drvdata(dsi);
	int ret;

	ret = mipi_dsi_detach(dsi);
	if (ret < 0)
		dev_err(&dsi->dev, "failed to detach from DSI host: %d\n", ret);

	drm_panel_remove(&ctx->panel);
}

static const struct of_device_id wks55fhd001_of_match[] = {
	{ .compatible = "wks,wks55fhd001-wct" },
	{ /* sentinel */ }
};
MODULE_DEVICE_TABLE(of, wks55fhd001_of_match);

static struct mipi_dsi_driver wks55fhd001_driver = {
	.probe  = wks55fhd001_probe,
	.remove = wks55fhd001_remove,
	.driver = {
		.name = "panel-wks55fhd001",
		.of_match_table = wks55fhd001_of_match,
	},
};
module_mipi_dsi_driver(wks55fhd001_driver);

MODULE_DESCRIPTION("WKS55FHD001-WCT 5.5-inch 1080x1920 HX8399 MIPI-DSI panel driver");
MODULE_LICENSE("GPL");
