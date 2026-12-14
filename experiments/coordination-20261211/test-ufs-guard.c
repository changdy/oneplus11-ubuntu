/* SPDX-License-Identifier: GPL-2.0-only */
#include <assert.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>

struct device_node { bool sm8550; };
struct device { const struct device_node *of_node; };
struct ufs_hba { const struct device *dev; unsigned int caps; };
struct ufs_qcom_host { struct { unsigned int major; } hw_ver; };

static bool salami_no_clk_scaling, salami_no_clk_gating, salami_board;
static struct ufs_qcom_host host = { .hw_ver = { .major = 7 } };

static bool of_machine_is_compatible(const char *name)
{
	return !strcmp(name, "oneplus,salami") && salami_board;
}

static bool of_device_is_compatible(const struct device_node *node, const char *name)
{
	return node && node->sm8550 && !strcmp(name, "qcom,sm8550-ufshc");
}

static void dev_info(const struct device *dev, const char *message)
{
	assert(dev->of_node && dev->of_node->sm8550 && salami_board);
	assert(!strcmp(message, "Salami trial: UFS clock gating disabled\n") ||
	       !strcmp(message, "Salami trial: UFS devfreq disabled\n"));
}

static struct ufs_qcom_host *ufshcd_get_variant(const struct ufs_hba *hba)
{
	assert(hba->dev);
	return &host;
}

static void ufs_qcom_set_host_caps(struct ufs_hba *hba)
{
	assert(hba->dev);
}

#include "ufs-caps-under-test.h"

static void check(bool board, const struct device_node *node, bool scaling, bool gating)
{
	const struct device dev = { .of_node = node };
	struct ufs_hba hba = { .dev = &dev, .caps = UFSHCD_CAP_CRYPTO };
	bool matched = board && node && node->sm8550;
	unsigned int expected = UFSHCD_CAP_CRYPTO | UFSHCD_CAP_AUTO_BKOPS_SUSPEND |
		UFSHCD_CAP_WB_EN | UFSHCD_CAP_RPM_AUTOSUSPEND |
		UFSHCD_CAP_AGGR_POWER_COLLAPSE | UFSHCD_CAP_TX_EQUALIZATION;

	if (!(matched && scaling))
		expected |= UFSHCD_CAP_CLK_SCALING | UFSHCD_CAP_WB_WITH_CLK_SCALING;
	if (!(matched && gating))
		expected |= UFSHCD_CAP_CLK_GATING | UFSHCD_CAP_HIBERN8_WITH_CLK_GATING;
	salami_board = board;
	salami_no_clk_scaling = scaling;
	salami_no_clk_gating = gating;
	ufs_qcom_set_caps(&hba);
	assert(hba.caps == expected);
}

int main(void)
{
	const struct device_node sm8550 = { .sm8550 = true };
	const struct device_node other = { .sm8550 = false };
	for (unsigned int flags = 0; flags < 4; flags++) {
		check(true, &sm8550, flags & 1, flags & 2);
		check(false, &sm8550, flags & 1, flags & 2);
		check(true, &other, flags & 1, flags & 2);
		check(true, NULL, flags & 1, flags & 2);
	}
	puts("PASS: both Salami clock guards are independent and leave other capabilities intact");
	return 0;
}
