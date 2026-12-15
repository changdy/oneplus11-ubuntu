// SPDX-License-Identifier: GPL-2.0-only
/* Udev trigger and logind backlight for the QEMU Phosh session. */
#include <linux/backlight.h>
#include <linux/miscdevice.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/platform_device.h>

static struct platform_device *panel;
static struct backlight_device *backlight;
static int applied = 60;

static int set_brightness(struct backlight_device *dev)
{
	applied = dev->props.brightness;
	return 0;
}

static int get_brightness(struct backlight_device *dev)
{
	return applied;
}

static const struct backlight_ops ops = {
	.update_status = set_brightness,
	.get_brightness = get_brightness,
};

static const struct file_operations fops = { .owner = THIS_MODULE };
static struct miscdevice trigger = {
	.minor = MISC_DYNAMIC_MINOR,
	.name = "fastrpc-adsp",
	.fops = &fops,
};

static int __init fixture_init(void)
{
	const struct backlight_properties props = {
		.type = BACKLIGHT_RAW,
		.scale = BACKLIGHT_SCALE_NON_LINEAR,
		.max_brightness = 100,
		.brightness = 60,
	};
	int ret;

	if (!of_machine_is_compatible("linux,dummy-virt"))
		return -ENODEV;
	panel = platform_device_register_simple("salami-virtual-panel", PLATFORM_DEVID_NONE, NULL, 0);
	if (IS_ERR(panel))
		return PTR_ERR(panel);
	backlight = backlight_device_register("salami-fixture", &panel->dev, NULL, &ops, &props);
	if (IS_ERR(backlight)) {
		platform_device_unregister(panel);
		return PTR_ERR(backlight);
	}
	ret = misc_register(&trigger);
	if (ret) {
		backlight_device_unregister(backlight);
		platform_device_unregister(panel);
	}
	return ret;
}

static void __exit fixture_exit(void)
{
	misc_deregister(&trigger);
	backlight_device_unregister(backlight);
	platform_device_unregister(panel);
}

module_init(fixture_init);
module_exit(fixture_exit);
MODULE_DESCRIPTION("QEMU-only SSC udev trigger and Phosh backlight");
MODULE_LICENSE("GPL");
