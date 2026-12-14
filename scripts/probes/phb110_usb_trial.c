// SPDX-License-Identifier: GPL-2.0-only
// Single cold-plug trial. Run from tmpfs with the gadget disconnected.
#include <linux/module.h>
#include <linux/of.h>
#include <linux/of_platform.h>
#include <linux/platform_device.h>
#include <linux/regmap.h>
#include "phb110-usb-tune.h"

static struct platform_device *repeater;

static int change_tuning(bool restore)
{
	struct device *dev = &repeater->dev;
	struct regmap *map;
	int ret = -ENODEV;

	device_lock(dev);
	if (device_is_bound(dev) && dev->parent &&
	    !strcmp(dev_name(dev->parent), "0-07") &&
	    !strcmp(dev->driver->name, "qcom-eusb2-repeater")) {
		map = dev_get_regmap(dev->parent, NULL);
		if (map) {
			if (restore)
				ret = phb110_restore(map, ARRAY_SIZE(phb110_fields));
			else
				ret = phb110_apply(map);
		}
	}
	device_unlock(dev);
	return ret;
}

static int __init phb110_trial_init(void)
{
	struct device_node *np;
	u32 base;
	int ret;

	if (!of_machine_is_compatible("oneplus,salami") ||
	    !of_machine_is_compatible("qcom,sm8550"))
		return -ENODEV;
	np = of_find_compatible_node(NULL, NULL, "qcom,pm8550b-eusb2-repeater");
	if (!np)
		return -ENODEV;
	if (of_device_is_available(np) && !of_property_read_u32(np, "reg", &base) &&
	    base == 0xfd00)
		repeater = of_find_device_by_node(np);
	of_node_put(np);
	if (!repeater)
		return -ENODEV;
	ret = change_tuning(false);
	if (ret)
		put_device(&repeater->dev);
	pr_info("phb110-usb: device trial result %d\n", ret);
	return ret;
}

static void __exit phb110_trial_exit(void)
{
	int ret = change_tuning(true);

	if (ret)
		pr_err("phb110-usb: restore failed %d, verify register readback\n", ret);
	else
		pr_info("phb110-usb: restored baseline\n");
	put_device(&repeater->dev);
}

module_init(phb110_trial_init);
module_exit(phb110_trial_exit);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("PHB110 temporary PM8550B device signal comparison");
