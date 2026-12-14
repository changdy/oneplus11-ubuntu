// SPDX-License-Identifier: GPL-2.0-only
#include <linux/backlight.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/platform_device.h>

static struct platform_device *panel;
static struct backlight_device *backlight;
static int applied_brightness;

static int fixture_set_brightness(struct backlight_device *device)
{
	applied_brightness = device->props.brightness;
	return 0;
}

static int fixture_get_brightness(struct backlight_device *device)
{
	return applied_brightness;
}

static const struct backlight_ops fixture_ops = {
	.update_status = fixture_set_brightness,
	.get_brightness = fixture_get_brightness,
};

static int __init fixture_init(void)
{
	const struct backlight_properties properties = {
		.type = BACKLIGHT_RAW,
		.scale = BACKLIGHT_SCALE_NON_LINEAR,
		.max_brightness = 100,
		.brightness = 60,
	};

	if (!of_machine_is_compatible("linux,dummy-virt"))
		return -ENODEV;

	panel = platform_device_register_simple("salami-virtual-panel", PLATFORM_DEVID_NONE, NULL, 0);
	if (IS_ERR(panel))
		return PTR_ERR(panel);

	applied_brightness = properties.brightness;
	backlight = backlight_device_register("salami-fixture", &panel->dev, NULL, &fixture_ops, &properties);
	if (IS_ERR(backlight)) {
		platform_device_unregister(panel);
		return PTR_ERR(backlight);
	}

	return 0;
}

static void __exit fixture_exit(void)
{
	backlight_device_unregister(backlight);
	platform_device_unregister(panel);
}

module_init(fixture_init);
module_exit(fixture_exit);
MODULE_DESCRIPTION("QEMU-only Salami backlight fixture");
MODULE_LICENSE("GPL");
