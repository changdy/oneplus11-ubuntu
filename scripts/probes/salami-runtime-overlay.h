/* SPDX-License-Identifier: GPL-2.0-only */
#ifndef SALAMI_RUNTIME_OVERLAY_H
#define SALAMI_RUNTIME_OVERLAY_H

#include <linux/module.h>
#include <linux/of.h>

struct salami_runtime_overlay {
	const u8 *start;
	const u8 *end;
	int (*check_target_tree)(void);
	int id;
	bool enabled;
	bool ready;
};

static int salami_runtime_overlay_set(const char *value,
				      const struct kernel_param *param)
{
	struct salami_runtime_overlay *overlay = param->arg;
	bool requested;
	int ret;

	ret = kstrtobool(value, &requested);
	if (ret)
		return ret;
	if (!overlay->ready)
		return -EBUSY;
	if (requested == overlay->enabled)
		return requested ? -EALREADY : 0;

	if (!requested) {
		ret = of_overlay_remove(&overlay->id);
		if (overlay->id <= 0) {
			overlay->enabled = false;
			module_put(THIS_MODULE);
		}
		return ret;
	}

	ret = overlay->check_target_tree();
	if (ret)
		return ret;
	if (!try_module_get(THIS_MODULE))
		return -ENODEV;

	ret = of_overlay_fdt_apply(overlay->start, overlay->end - overlay->start,
				   &overlay->id, NULL);
	if (ret && overlay->id > 0)
		of_overlay_remove(&overlay->id);
	/* Retain the module reference if any part of the overlay remains. */
	overlay->enabled = overlay->id > 0;
	if (!overlay->enabled)
		module_put(THIS_MODULE);
	return ret;
}

static int salami_runtime_overlay_get(char *buffer,
				      const struct kernel_param *param)
{
	struct salami_runtime_overlay *overlay = param->arg;
	struct kernel_param enabled = { .arg = &overlay->enabled };

	return param_get_bool(buffer, &enabled);
}

static const struct kernel_param_ops salami_runtime_overlay_ops = {
	.set = salami_runtime_overlay_set,
	.get = salami_runtime_overlay_get,
};

#endif
