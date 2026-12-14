// SPDX-License-Identifier: GPL-2.0-only
#include <linux/leds.h>
#include <linux/module.h>
#include <linux/platform_device.h>

static bool legacy_only;
module_param(legacy_only, bool, 0444);

static struct platform_device *fixture;

static void set_brightness(struct led_classdev *led, enum led_brightness brightness)
{
}

static struct led_classdev old_name = {
	.name = "white:flash-0",
	.max_brightness = 15,
	.brightness_set = set_brightness,
};

static struct led_classdev new_name = {
	.name = "white:flash",
	.max_brightness = 15,
	.brightness_set = set_brightness,
};

static int __init fixture_init(void)
{
	int ret;

	fixture = platform_device_register_simple("salami-torch-fixture", PLATFORM_DEVID_NONE, NULL, 0);
	if (IS_ERR(fixture))
		return PTR_ERR(fixture);
	ret = devm_led_classdev_register(&fixture->dev, &old_name);
	if (ret == 0 && !legacy_only)
		ret = devm_led_classdev_register(&fixture->dev, &new_name);
	if (ret)
		platform_device_unregister(fixture);
	return ret;
}

static void __exit fixture_exit(void)
{
	platform_device_unregister(fixture);
}

module_init(fixture_init);
module_exit(fixture_exit);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Two simulated LEDs to verify the Salami torch name and brightness path");
