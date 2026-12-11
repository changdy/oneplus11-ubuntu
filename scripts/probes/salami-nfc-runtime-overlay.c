// SPDX-License-Identifier: GPL-2.0-only
#include <linux/init.h>
#include <linux/module.h>
#include <linux/of.h>
#include "salami-runtime-overlay.h"

extern const u8 salami_nfc_dtbo_start[], salami_nfc_dtbo_end[];

static int check_target_tree(void)
{
	static const struct {
		const char *path;
		phandle expected;
	} providers[] = {
		{ "/soc@0/pinctrl@f100000", 0x7b },
		{ "/soc@0/rsc@17a00000/clock-controller", 0x02 },
		{ "/soc@0/rsc@17a00000/regulators-0/ldo15", 0x86 },
	};
	struct device_node *bus __free(device_node) =
		of_find_node_by_path("/soc@0/geniqup@ac0000/i2c@a80000");
	struct device_node *pins __free(device_node) =
		of_find_node_by_path("/soc@0/pinctrl@f100000/salami-nfc-trial");
	const char *status;
	unsigned int i;

	if (!bus || pins || !of_device_is_compatible(bus, "qcom,geni-i2c") ||
	    of_property_read_string(bus, "status", &status) ||
	    strcmp(status, "disabled") || of_get_child_count(bus))
		return -ENODEV;

	for (i = 0; i < ARRAY_SIZE(providers); i++) {
		struct device_node *node __free(device_node) =
			of_find_node_by_path(providers[i].path);

		if (!node || node->phandle != providers[i].expected) {
			pr_err("Salami NFC overlay: unexpected provider %s\n", providers[i].path);
			return -ENODEV;
		}
	}
	return 0;
}

static struct salami_runtime_overlay nfc_overlay = {
	.start = salami_nfc_dtbo_start,
	.end = salami_nfc_dtbo_end,
	.check_target_tree = check_target_tree,
};
module_param_cb(enabled, &salami_runtime_overlay_ops, &nfc_overlay, 0600);
MODULE_PARM_DESC(enabled, "Apply or remove the verified PHB110 NFC overlay");

static int __init salami_nfc_runtime_init(void)
{
	if (!of_machine_is_compatible("oneplus,salami"))
		return -ENODEV;
	nfc_overlay.ready = true;
	return 0;
}

static void __exit salami_nfc_runtime_exit(void)
{
	WARN_ON(nfc_overlay.enabled);
}

module_init(salami_nfc_runtime_init);
module_exit(salami_nfc_runtime_exit);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Temporary OnePlus Salami NFC device-tree overlay");
