/* SPDX-License-Identifier: GPL-2.0 */
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <errno.h>

typedef uint32_t u32;
#define MIN_IB_BW 400000000
#define Bps_to_icc(n) ((n) / 1000)
#define REG_MDSS_HW_VERSION 0
#define ERR_PTR(n) ((void *)(intptr_t)(n))
#define IS_ERR(p) ((uintptr_t)(p) >= (uintptr_t)-4095)
#define PTR_ERR(p) ((int)(intptr_t)(p))
#define dev_err(...) do {} while (0)
#define dev_err_probe(...) do {} while (0)
#define DBG(...) do {} while (0)

struct device { int dummy; };
struct platform_device { struct device dev; };
struct mdss_data { int dummy; };
struct msm_mdss {
	struct device *dev;
	unsigned int num_mdp_paths;
	void *mdp_path[2], *reg_bus_path;
	u32 reg_bus_bw;
	int num_clocks;
	void *clocks, *mmio;
	bool is_mdp5, runtime_pm_held;
	const struct mdss_data *mdss_data;
};

struct clk { int dummy; };
struct msm_dsi_cfg_handler { int dummy; };
struct msm_dsi_host { struct platform_device *pdev; void *ctrl_base; };

static int timeout, votes, clk_ons, clk_offs, version_reads, pm_usage, pm_error;
static struct clk clock;
static struct msm_dsi_cfg_handler cfg;

static int icc_set_bw(void *path, u32 avg, u32 peak)
{
	votes++;
	return votes == 1 ? timeout : 0;
}
static int clk_bulk_prepare_enable(int n, void *clk) { clk_ons++; return 0; }
static void msm_mdss_4x_setup_ubwc(struct msm_mdss *mdss) {}
static void msm_mdss_5x_setup_ubwc(struct msm_mdss *mdss) {}
static void msm_mdss_6x_setup_ubwc(struct msm_mdss *mdss) {}
static u32 readl_relaxed(void *pointer) { return 0; }

static struct clk *msm_clk_get(struct platform_device *p, const char *name) { return &clock; }
static int pm_runtime_get_sync(struct device *d) { pm_usage++; return pm_error; }
static void pm_runtime_put_sync(struct device *d) { assert(pm_usage-- == 1); }
static int clk_prepare_enable(struct clk *clk) { clk_ons++; return 0; }
static void clk_disable_unprepare(struct clk *clk) { clk_offs++; }
static int dsi_get_version(void *base, u32 *major, u32 *minor)
{
	version_reads++;
	return 0;
}
static const struct msm_dsi_cfg_handler *msm_dsi_cfg_get(u32 major, u32 minor) { return &cfg; }

#include "mdss-under-test.h"

int main(void)
{
	struct msm_mdss mdss = { .num_mdp_paths = 1, .runtime_pm_held = HELD };
	struct platform_device pdev = {};
	struct msm_dsi_host dsi = { .pdev = &pdev };

	timeout = -ETIMEDOUT;
	int ret = msm_mdss_enable(&mdss);
	if (HELD) {
		assert(ret == -ETIMEDOUT && votes == 1 && clk_ons == 0);
		printf("PASS held MDSS: ICC timeout returns before second vote and clocks\n");
	} else {
		assert(ret == 0 && votes == 2 && clk_ons == 1);
		printf("REPRO restored MDSS: ICC timeout followed by CPU vote and clock enable\n");
	}

	pm_error = -EBUSY;
	int clocks_before = clk_ons;
	assert(dsi_get_config(&dsi) == &cfg);
	assert(version_reads == 1 && clk_ons == clocks_before + 1 && !pm_usage);
	printf("REPRO DSI probe: failed parent resume followed by version MMIO\n");
}
