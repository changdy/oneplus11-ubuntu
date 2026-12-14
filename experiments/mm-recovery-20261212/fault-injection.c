/* SPDX-License-Identifier: GPL-2.0 */
#include <assert.h>
#include <errno.h>
#include <limits.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

typedef uint32_t u32;
#define INT_ERR(err) ((void *)(intptr_t)(err))
#define PTR_ERR(ptr) ((int)(intptr_t)(ptr))
#define IS_ERR(ptr) ((uintptr_t)(ptr) >= (uintptr_t)-4095)
#define WARN(cond, ...) (cond)
#define clamp_t(type, v, lo, hi) ((type)(v) < (type)(lo) ? (type)(lo) : \
				  ((type)(v) > (type)(hi) ? (type)(hi) : (type)(v)))
#define abs(value) __builtin_labs((long)(value))
#define dev_err(...) do {} while (0)
#define dev_warn(...) do {} while (0)
#define msecs_to_jiffies(ms) (ms)
#define HW_RESPONSE_TIMEOUT_VALUE 1000

struct device { void *data; };
static struct device dev;
static int fault, failed_path, clocks, ctrl_events, wake_irqs, on_salami;
static int timeout_write_attempts;

static bool of_machine_is_compatible(const char *compat)
{
	assert(!strcmp(compat, "oneplus,salami"));
	return on_salami;
}

/* Iris bulk interconnect, with the first path applied before failing a later path. */
struct icc_bulk_data {
	const char *name;
	u32 avg_bw, peak_bw;
};
struct icc_info { const char *name; u32 bw_min_kbps, bw_max_kbps; };
struct iris_core;
struct iris_vpu_ops {
	int (*power_on_controller)(struct iris_core *);
	int (*power_on_hw)(struct iris_core *);
	void (*power_off_controller)(struct iris_core *);
};
struct iris_platform_data {
	const struct icc_info *icc_tbl;
	const struct iris_vpu_ops *vpu_ops;
};
struct iris_firmware_data { void (*init_hfi_ops)(struct iris_core *); };
enum { IRIS_CORE_DEINIT, IRIS_CORE_INIT, IRIS_CORE_ERROR };
struct iris_core {
	struct device *dev;
	const struct iris_platform_data *iris_platform_data;
	const struct iris_firmware_data *iris_firmware_data;
	struct icc_bulk_data *icc_tbl;
	unsigned int icc_count;
	struct { unsigned long icc_bw; u32 clk_freq; } power;
	int state, lock, irq, intr_status, core_init_done;
	bool powered, wdt_irq_disabled;
};
static int iris_votes, iris_queues, iris_registers, iris_boots, iris_power_steps, irq_count;
static u32 iris_applied_bw[2];

static int icc_bulk_set_bw(int n, const struct icc_bulk_data *paths)
{
	iris_votes++;
	assert(n == 2);
	for (int i = 0; i < n; i++) {
		if (fault && i == failed_path)
			return fault;
		iris_applied_bw[i] = paths[i].avg_bw;
	}
	return 0;
}
static int iris_opp_set_rate(struct device *d, unsigned long freq) { return 0; }
static void iris_vpu_set_preset_registers(struct iris_core *core) { iris_registers++; }
static void iris_vpu_interrupt_init(struct iris_core *core) {}
static void enable_irq(int irq) { irq_count++; }
static int iris_vpu_power_on(struct iris_core *core);
static int iris_hfi_queues_init(struct iris_core *core) { iris_queues++; return 0; }
static void iris_hfi_queues_deinit(struct iris_core *core) { assert(iris_queues-- == 1); }
static int iris_fw_load(struct iris_core *core) { return 0; }
static void iris_fw_unload(struct iris_core *core) {}
static void iris_vpu_power_off(struct iris_core *core) {}
static int iris_vpu_boot_firmware(struct iris_core *core) { iris_boots++; return 0; }
static int iris_vpu_switch_to_hwmode(struct iris_core *core) { return 0; }
static int iris_hfi_core_init(struct iris_core *core) { return 0; }
static int wait_for_completion_timeout(int *completion, int timeout) { return 1; }
static void mutex_lock(int *mutex) { assert((*mutex)++ == 0); }
static void mutex_unlock(int *mutex) { assert((*mutex)-- == 1); }

/* GMU startup resources, OPP vote, MMIO, IRQs and firmware handshakes. */
struct platform_device { struct device dev; };
struct msm_gpu { struct platform_device *pdev; };
struct adreno_gpu { struct msm_gpu base; };
struct a6xx_gmu {
	struct device *dev;
	bool initialized, hung, legacy;
	int current_perf_index, gpu_freqs[1], gmu_irq, hfi_irq;
	int nr_clocks;
	void *clocks, *core_clk, *hub_clk;
};
struct a6xx_gpu { struct adreno_gpu base; struct a6xx_gmu gmu; };
struct dev_pm_opp { int dummy; };
enum { GMU_WARM_BOOT, GMU_COLD_BOOT, REG_A6XX_GMU_AO_HOST_INTERRUPT_CLR,
       REG_A6XX_GMU_AO_HOST_INTERRUPT_MASK, REG_A7XX_CX_MISC_TCM_RET_CNTL,
       REG_A6XX_GMU_GENERAL_7, REG_A6XX_GMU_GMU2HOST_INTR_CLR,
       REG_A6XX_GMU_GMU2HOST_INTR_MASK, A6XX_GMU_IRQ_MASK };
static int opp_gets, opp_sets, opp_puts, gmu_mmio, gmu_fw, gmu_hfi, gmu_domain, gmu_usage;
static struct dev_pm_opp test_opp;

static struct dev_pm_opp *dev_pm_opp_find_freq_exact(struct device *d,
						     unsigned long freq, bool avail)
{
	assert(freq == 680000000 && avail);
	opp_gets++;
	return fault == -ENOENT ? INT_ERR(-ENOENT) : &test_opp;
}
static int dev_pm_opp_set_opp(struct device *d, struct dev_pm_opp *opp)
{
	assert(opp == &test_opp);
	opp_sets++;
	return fault;
}
static void dev_pm_opp_put(struct dev_pm_opp *opp) { assert(opp == &test_opp); opp_puts++; }
static int pm_runtime_get_sync(struct device *d) { gmu_usage++; return 0; }
static int pm_runtime_put(struct device *d) { assert(gmu_usage-- == 1); return 0; }
static int a6xx_gmu_gxpd_get(struct a6xx_gmu *gmu) { gmu_domain++; return 0; }
static int a6xx_gmu_gxpd_put(struct a6xx_gmu *gmu) { assert(gmu_domain-- == 1); return 0; }
static int clk_set_rate(void *clk, unsigned long freq) { return 0; }
static int clk_bulk_prepare_enable(int n, void *clk) { clocks++; return 0; }
static void clk_bulk_disable_unprepare(int n, void *clk) { assert(clocks-- == 1); }
static bool adreno_is_a740_family(struct adreno_gpu *a) { return true; }
static bool adreno_is_a7xx(struct adreno_gpu *a) { return true; }
static bool adreno_is_a8xx(struct adreno_gpu *a) { return false; }
static int a6xx_gmu_secure_init(struct a6xx_gpu *gpu) { return 0; }
static void a8xx_gpu_get_slice_info(struct msm_gpu *gpu) {}
static void gmu_write(struct a6xx_gmu *gmu, int reg, u32 value) { gmu_mmio++; }
static u32 gmu_read(struct a6xx_gmu *gmu, int reg) { return 0; }
static u32 a6xx_cx_misc_read(struct a6xx_gpu *gpu, int reg) { return 0; }
static int a6xx_gmu_fw_start(struct a6xx_gmu *gmu, int status) { gmu_fw++; return 0; }
static int a6xx_hfi_start(struct a6xx_gmu *gmu, int status) { gmu_hfi++; return 0; }
static unsigned int a6xx_gmu_cm3_fault_irq(struct a6xx_gmu *gmu) { return 0; }
static void a6xx_gmu_set_initial_freq(struct msm_gpu *gpu, struct a6xx_gmu *gmu) {}
static void disable_irq(int irq) { irq_count--; }
static void a6xx_rpmh_stop(struct a6xx_gmu *gmu) {}

/* DWC3 glue startup with separate DDR and apps bandwidth votes. */
struct icc_path { bool voted; int id; };
struct dwc3 { int dummy; };
struct dwc3_qcom {
	bool is_suspended, host;
	int num_clocks, num_ports;
	void *clks, *qscratch_base;
	struct device *dev;
	struct icc_path *icc_path_ddr, *icc_path_apps;
	struct dwc3 dwc;
};
#define DEV_DWC3_OFFSET __builtin_offsetof(struct dwc3_qcom, dwc)
#define to_dwc3_qcom(d) ((struct dwc3_qcom *)((char *)(d) - DEV_DWC3_OFFSET))
static int pwr_evnt_irq_stat_reg[1];
enum { PWR_EVNT_LPM_IN_L2_MASK = 1, PWR_EVNT_LPM_OUT_L2_MASK = 2 };
static int usb_core_resumes, usb_icc_calls, usb_ddr_unvotes;
static bool dwc3_qcom_is_host(struct dwc3_qcom *qcom) { return qcom->host; }
static void dwc3_qcom_disable_interrupts(struct dwc3_qcom *qcom) { assert(wake_irqs-- == 1); }
static void dwc3_qcom_enable_interrupts(struct dwc3_qcom *qcom) { assert(wake_irqs++ == 0); }
static void dwc3_qcom_setbits(void *base, u32 reg, u32 bits) { ctrl_events++; }
static void *dev_get_drvdata(const struct device *d) { return d->data; }
static int dwc3_runtime_resume(struct dwc3 *dwc) { usb_core_resumes++; return 0; }
static int icc_enable(struct icc_path *path)
{
	usb_icc_calls++;
	if (fault && path->id == failed_path)
		return fault;
	path->voted = true;
	return 0;
}
static int icc_disable(struct icc_path *path)
{
	assert(path->id == 0 && path->voted);
	path->voted = false;
	usb_ddr_unvotes++;
	return 0;
}

#include "recovery-under-test.h"

static int iris_power_on_stub(struct iris_core *c)
{
	iris_power_steps++;
	return 0;
}
static void iris_power_off_stub(struct iris_core *c) {}
static void iris_init_hfi_stub(struct iris_core *c) {}

static void test_iris(int path)
{
	static const struct icc_info caps[] = {
		{ "cpu-cfg", 1000, 100000 },
		{ "video-mem", 1000, 15000000 },
	};
	static const struct iris_vpu_ops ops = {
		iris_power_on_stub, iris_power_on_stub, iris_power_off_stub,
	};
	static const struct iris_platform_data data = { caps, &ops };
	static const struct iris_firmware_data fw = { iris_init_hfi_stub };
	struct icc_bulk_data votes[] = {
		{ "cpu-cfg", 1000, 0 },
		{ "video-mem", 1000, 0 },
	};
	struct iris_core core = { .dev = &dev, .iris_platform_data = &data,
		.iris_firmware_data = &fw, .icc_tbl = votes, .icc_count = 2 };

	iris_votes = iris_queues = iris_registers = iris_boots = iris_power_steps = irq_count = 0;
	memset(iris_applied_bw, 0, sizeof(iris_applied_bw));
	fault = -ETIMEDOUT;
	failed_path = path;
	assert(iris_core_init(&core) == -ETIMEDOUT);
	assert(core.state == IRIS_CORE_DEINIT && iris_queues == 0 &&
	       !core.powered && !irq_count && !core.lock);
	assert(iris_votes == 1 && !iris_registers && !iris_boots);
	if (!CANDIDATE) {
		assert(iris_core_init(&core) == 0);
		assert(iris_applied_bw[1] == 0 && iris_votes == 1);
		assert(iris_registers == 1 && iris_boots == 1 && core.powered);
		printf("REPRO Iris path%d: second open skipped the failed BW and touched hardware\n", path);
		return;
	}
	assert(core.power.icc_bw == 0 && votes[1].avg_bw == 1000);
	assert(iris_core_init(&core) == -ETIMEDOUT);
	assert(iris_votes == 2 && !iris_registers && !iris_boots);
	assert(core.state == IRIS_CORE_DEINIT && iris_queues == 0 && !core.lock);
	fault = 0;
	assert(iris_core_init(&core) == 0 && core.powered);
	assert(iris_registers == 1 && iris_boots == 1 && iris_power_steps == 2);
	assert(iris_votes == 3 && iris_applied_bw[1] == 15000000 && core.power.icc_bw == 15000000);
	assert(iris_set_icc_bw(&core, INT_MAX) == 0 && iris_votes == 3);
	fault = -ETIMEDOUT;
	assert(iris_set_icc_bw(&core, 14900000) == -ETIMEDOUT && iris_votes == 4);
	assert(core.power.icc_bw == 0 && votes[1].avg_bw == 15000000);
	fault = 0;
	assert(iris_set_icc_bw(&core, 15000000) == 0 && iris_votes == 5);
	printf("PASS Iris path%d: no hardware before a real vote; retry, deadband and valid vote preserved\n", path);
}

static void test_gmu(void)
{
	struct platform_device pdev = {};
	struct a6xx_gpu gpu = { .base.base.pdev = &pdev,
		.gmu = { .dev = &dev, .initialized = true, .gpu_freqs = {680000000} } };

	on_salami = 1;
	fault = -ETIMEDOUT;
	clocks = gmu_domain = gmu_usage = irq_count = gmu_fw = gmu_hfi = gmu_mmio = 0;
	opp_gets = opp_sets = opp_puts = 0;
	int rc = a6xx_gmu_resume(&gpu);
	assert(opp_gets == 1 && opp_sets == 1 && opp_puts == 1);
	if (!CANDIDATE) {
		assert(rc == 0 && gmu_fw == 1 && gmu_hfi == 1 && irq_count == 2);
		printf("REPRO GMU: firmware and HFI started after initial OPP TIMEDOUT\n");
		return;
	}
	assert(rc == -ETIMEDOUT && !gmu_fw && !gmu_hfi && !irq_count && !gmu_mmio);
	assert(!clocks && !gmu_domain && !gmu_usage);
	fault = -ENOENT;
	assert(a6xx_gmu_resume(&gpu) == -ENOENT);
	assert(opp_sets == 1 && !gmu_fw && !gmu_domain && !clocks && !gmu_usage);
	fault = 0;
	assert(a6xx_gmu_resume(&gpu) == 0);
	assert(opp_sets == 2 && gmu_fw == 1 && gmu_hfi == 1 && irq_count == 2);
	printf("PASS GMU: exact OPP error before IRQ/HFI, references released, real retry starts FW\n");
}

static void test_usb(int path, bool host)
{
	struct icc_path paths[] = { { .id = 0 }, { .id = 1 } };
	struct dwc3_qcom q = { .dev = &dev, .is_suspended = true, .host = host,
		.num_ports = 1, .icc_path_ddr = &paths[0], .icc_path_apps = &paths[1] };

	dev.data = &q.dwc;
	fault = -ETIMEDOUT;
	on_salami = 1;
	failed_path = path;
	clocks = ctrl_events = usb_core_resumes = usb_icc_calls = usb_ddr_unvotes = 0;
	wake_irqs = host;
	int rc = dwc3_qcom_runtime_resume(&dev);
	assert(usb_icc_calls == path + 1 && usb_ddr_unvotes == path);
	if (!CANDIDATE) {
		assert(!rc && !q.is_suspended && usb_core_resumes == 1 && ctrl_events == 1);
		printf("REPRO DWC3 path%d: glue cleared L2 state and called core after timeout\n", path);
		return;
	}
	assert(rc == -ETIMEDOUT && q.is_suspended && !clocks &&
	       !usb_core_resumes && !ctrl_events && wake_irqs == host);
	assert(!paths[0].voted && !paths[1].voted);
	fault = 0;
	assert(dwc3_qcom_runtime_resume(&dev) == 0);
	assert(!q.is_suspended && clocks == 1 && ctrl_events == 1 && usb_core_resumes == 1);
	assert(paths[0].voted && paths[1].voted && !wake_irqs);
	printf("PASS DWC3 path%d host%d: no core/MMIO on failure; wake state restored; real retry succeeds\n",
	       path, host);
}

int main(void)
{
	test_iris(0);
	test_iris(1);
	test_gmu();
	test_usb(0, false);
	test_usb(1, true);
}
