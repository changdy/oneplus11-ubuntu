// SPDX-License-Identifier: GPL-2.0-only
#include <linux/init.h>
#include <linux/of_platform.h>
#include <linux/platform_device.h>
#include "salami-runtime-overlay.h"

extern const u8 salami_hall_dtbo_start[], salami_hall_dtbo_end[];

static bool platform_is_bound(struct device_node *node)
{
	struct platform_device *device = of_find_device_by_node(node);
	bool bound;

	if (!device)
		return false;
	device_lock(&device->dev);
	bound = device_is_bound(&device->dev);
	device_unlock(&device->dev);
	platform_device_put(device);
	return bound;
}

static bool pmic_b_has_hall_ldos(struct device_node *rsc)
{
	for_each_available_child_of_node_scoped(rsc, provider) {
		struct device_node *ldo1 __free(device_node) = NULL;
		struct device_node *ldo2 __free(device_node) = NULL;
		const char *pmic_id;

		if (of_property_read_string(provider, "qcom,pmic-id", &pmic_id) ||
		    strcmp(pmic_id, "b"))
			continue;
		ldo1 = of_get_child_by_name(provider, "ldo1");
		ldo2 = of_get_child_by_name(provider, "ldo2");
		if (ldo1 || ldo2)
			return true;
	}
	return false;
}

static int check_target_tree(void)
{
	struct device_node *rsc __free(device_node) =
		of_find_node_by_path("/soc@0/rsc@17a00000");
	struct device_node *pmic __free(device_node) =
		of_find_node_by_path("/soc@0/rsc@17a00000/regulators-0");
	struct device_node *hub __free(device_node) =
		of_find_node_by_path("/soc@0/geniqup@8c0000");
	struct device_node *bus __free(device_node) =
		of_find_node_by_path("/soc@0/geniqup@8c0000/i2c@884000");
	struct device_node *pinctrl __free(device_node) =
		of_find_node_by_path("/soc@0/pinctrl@f100000");
	struct device_node *selector __free(device_node) =
		of_find_node_by_path("/hall-identify");
	const char *pmic_id, *status;

	if (!rsc || !pmic ||
	    !of_device_is_compatible(pmic, "qcom,pm8550-rpmh-regulators") ||
	    of_property_read_string(pmic, "qcom,pmic-id", &pmic_id) ||
	    strcmp(pmic_id, "b") || !platform_is_bound(rsc) ||
	    !platform_is_bound(pmic) || pmic_b_has_hall_ldos(rsc)) {
		pr_err("Salami Hall overlay: unexpected RPMh provider or existing Hall LDOs\n");
		return -ENODEV;
	}
	if (!hub || !bus || !platform_is_bound(hub) ||
	    !of_device_is_compatible(bus, "qcom,geni-i2c") ||
	    of_property_read_string(bus, "status", &status) ||
	    strcmp(status, "disabled") || of_get_child_count(bus) ||
	    !pinctrl || pinctrl->phandle != 0x7b || selector) {
		pr_err("Salami Hall overlay: unexpected I2C, pinctrl or selector topology\n");
		return -ENODEV;
	}
	return 0;
}

static struct salami_runtime_overlay hall_overlay = {
	.start = salami_hall_dtbo_start,
	.end = salami_hall_dtbo_end,
	.check_target_tree = check_target_tree,
};
module_param_cb(enabled, &salami_runtime_overlay_ops, &hall_overlay, 0600);
MODULE_PARM_DESC(enabled, "Apply or remove the verified PHB110 Hall overlay");

static int __init salami_hall_runtime_init(void)
{
	if (!of_machine_is_compatible("oneplus,salami"))
		return -ENODEV;
	hall_overlay.ready = true;
	return 0;
}

static void __exit salami_hall_runtime_exit(void)
{
	WARN_ON(hall_overlay.enabled);
}

module_init(salami_hall_runtime_init);
module_exit(salami_hall_runtime_exit);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Temporary OnePlus Salami Hall device-tree overlay");
