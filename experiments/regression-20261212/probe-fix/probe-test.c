// SPDX-License-Identifier: GPL-2.0-only
/* Driver functions are extracted from the exact before/after source. */
#include <assert.h>
#include <errno.h>
#include <setjmp.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <dt-bindings/soc/qcom,rpmh-rsc.h>

typedef uint32_t u32;
typedef unsigned long long u64;
#define __init
#define __iomem
#define __ro_after_init
#define GFP_KERNEL 0
#define ARRAY_SIZE(values) (sizeof(values) / sizeof((values)[0]))
#define BITS_PER_BYTE 8
#define BIT(n) (1UL << (n))
#define TCS_TYPE_NR 4
#define MAX_TCS_PER_TYPE 3
#define MAX_TCS_NR 12
#define IRQF_TRIGGER_HIGH BIT(0)
#define IRQF_NO_SUSPEND BIT(1)
#define IS_ERR(ptr) ((uintptr_t)(ptr) >= (uintptr_t)-4095)
#define PTR_ERR(ptr) ((intptr_t)(ptr))
#define for_each_set_bit(i, mask, n) \
	for ((i) = 0; (i) < (n); (i)++) if (*(mask) & BIT(i))
#define early_param(name, fn) static int (* const set_diag)(char *) = fn

struct device_node {
	u32 id;
	const char *label;
	u32 active_slots;
};

struct device {
	struct device_node *of_node;
	void *pm_domain;
	void *data;
};

struct platform_device { struct device dev; };

struct rsc_drv;
struct tcs_group {
	struct rsc_drv *drv;
	u32 type, num_tcs, ncpt, mask, offset;
};

struct rsc_drv {
	void *base, *tcs_base;
	u32 *regs;
	struct device *dev;
	const char *name;
	u32 id;
	int irq, lock, tcs_wait;
	unsigned long tcs_in_use[1];
	u32 salami_mm_addr[2], num_tcs;
	struct { u32 major, minor; } ver;
	struct tcs_group tcs[TCS_TYPE_NR];
	struct mm_boot_diag *mm_boot;
	struct { void (*notifier_call)(void); } rsc_pm;
	struct { int cache_lock, cache, batch_cache; } client;
};

enum { NULL_DEVICE_TRAP = -2000 };
static struct platform_device pdev;
static struct device_node node;
static struct rsc_drv *driver_alloc;
static void *diagnostic_alloc;
static u32 mmio[4096];
static unsigned int alloc_calls, diagnostic_markers, irq_calls, child_calls;
static bool salami, fail_diagnostic, salami_mm_stall_guard;
static jmp_buf null_device;

static int cmd_db_ready(void) { return 0; }

static u32 cmd_db_read_addr(const char *resource)
{
	if (!strcmp(resource, "MM0"))
		return 0x50030;
	if (!strcmp(resource, "MM1"))
		return 0x50034;
	assert(!strcmp(resource, "mmcx.lvl"));
	return 0x30080;
}

static int kstrtobool(const char *value, bool *result)
{
	assert(value && (strcmp(value, "0") == 0 || strcmp(value, "1") == 0));
	*result = !strcmp(value, "1");
	return 0;
}

static bool of_machine_is_compatible(const char *machine)
{
	assert(!strcmp(machine, "oneplus,salami"));
	return salami;
}

static void *devm_kzalloc(struct device *dev, size_t size, int flag)
{
	(void)flag;
	alloc_calls++;
	if (alloc_calls == 1) {
		assert(dev == &pdev.dev && size == sizeof(*driver_alloc));
		driver_alloc = calloc(1, size);
		assert(driver_alloc);
		return driver_alloc;
	}

	assert(alloc_calls == 2 && !irq_calls && !child_calls);
	if (!dev)
		longjmp(null_device, 1);
	assert(dev == &pdev.dev && driver_alloc->dev == dev);
	if (fail_diagnostic)
		return NULL;
	diagnostic_alloc = calloc(1, size);
	assert(diagnostic_alloc);
	return diagnostic_alloc;
}

static const char *dev_name(const struct device *dev)
{
	assert(dev == &pdev.dev);
	return "17a00000.rsc";
}

static const char *of_get_property(struct device_node *dn, const char *name, void *len)
{
	assert(!strcmp(name, "label") && !len && dn == &node);
	return dn->label;
}

static int of_property_read_u32(struct device_node *dn, const char *name, u32 *value)
{
	assert(dn == &node);
	if (!strcmp(name, "qcom,drv-id"))
		*value = dn->id;
	else {
		assert(!strcmp(name, "qcom,tcs-offset"));
		*value = 0xd00;
	}
	return 0;
}

static int of_property_count_u32_elems(struct device_node *dn, const char *name)
{
	assert(dn == &node && !strcmp(name, "qcom,tcs-config"));
	return 8;
}

static int of_property_read_u32_index(struct device_node *dn, const char *name,
				     int index, u32 *value)
{
	const u32 cells[] = { ACTIVE_TCS, dn->active_slots, SLEEP_TCS, 2,
			      WAKE_TCS, 2, CONTROL_TCS, 0 };

	assert(dn == &node && !strcmp(name, "qcom,tcs-config"));
	assert(index >= 0 && (unsigned int)index < ARRAY_SIZE(cells));
	*value = cells[index];
	return 0;
}

static void *devm_platform_ioremap_resource_byname(struct platform_device *platform, const char *name)
{
	char expected[10];

	assert(platform == &pdev);
	snprintf(expected, sizeof(expected), "drv-%d", node.id);
	assert(!strcmp(name, expected));
	return mmio;
}

static u32 readl_relaxed(const void *address)
{
	uintptr_t offset = (uintptr_t)address - (uintptr_t)mmio;

	assert(offset <= sizeof(mmio) - sizeof(u32) && !(offset % sizeof(u32)));
	return mmio[offset / sizeof(u32)];
}

static void writel_relaxed(u32 value, void *address)
{
	uintptr_t offset = (uintptr_t)address - (uintptr_t)mmio;

	assert(irq_calls == 1);
	assert(offset <= sizeof(mmio) - sizeof(u32) && !(offset % sizeof(u32)));
	mmio[offset / sizeof(u32)] = value;
}

static void spin_lock_init(int *lock) { *lock = 0; }
static void init_waitqueue_head(int *queue) { *queue = 0; }
static void INIT_LIST_HEAD(int *head) { *head = 0; }

static void bitmap_zero(unsigned long *mask, int count)
{
	assert(count == MAX_TCS_NR);
	*mask = 0;
}

static int platform_get_irq(struct platform_device *platform, u32 id)
{
	assert(platform == &pdev && id == node.id);
	return 14;
}

static void tcs_tx_done(void) {}
static void rpmh_rsc_cpu_pm_callback(void) {}
static void rpmh_rsc_cpu_pm_unregister(void *data) { (void)data; }
static int cpu_pm_register_notifier(void *data) { (void)data; return 0; }

static int rpmh_rsc_pd_attach(struct rsc_drv *drv, struct device *dev)
{
	assert(drv && dev == &pdev.dev);
	return 0;
}

static int devm_add_action_or_reset(struct device *dev, void (*fn)(void *), void *data)
{
	assert(dev == &pdev.dev && fn && data);
	return 0;
}

static int devm_request_irq(struct device *dev, int irq, void (*fn)(void),
			    unsigned long flags, const char *name, void *data)
{
	assert(dev == &pdev.dev && irq == 14 && fn == tcs_tx_done);
	assert(flags == (IRQF_TRIGGER_HIGH | IRQF_NO_SUSPEND));
	assert(name && data == driver_alloc);
	irq_calls++;
	return 0;
}

static void dev_set_drvdata(struct device *dev, void *data)
{
	assert(dev == &pdev.dev && data == driver_alloc);
	dev->data = data;
}

static int devm_of_platform_populate(struct device *dev)
{
	assert(dev == &pdev.dev && dev->data == driver_alloc && driver_alloc->dev == dev);
	child_calls++;
	return 0;
}

static void observe_msg(struct device *dev, const char *fmt, ...)
{
	assert(dev == &pdev.dev);
	if (strstr(fmt, "MM boot diagnostic enabled")) {
		assert(!irq_calls && !child_calls);
		diagnostic_markers++;
	}
}
#define dev_info observe_msg
#define dev_warn observe_msg
#define dev_err_probe(dev, error, ...) ((void)(dev), (error))

#include "probe-under-test.h"

static void reset(bool board, bool diagnostic, bool guard, u32 id, const char *label,
		  u32 active_slots)
{
	assert(!driver_alloc && !diagnostic_alloc);
	node = (struct device_node) { id, label, active_slots };
	pdev = (struct platform_device) { .dev = { .of_node = &node } };
	salami = board;
	salami_mm_stall_guard = guard;
	assert(!set_diag(diagnostic ? "1" : "0"));
	fail_diagnostic = false;
	alloc_calls = diagnostic_markers = irq_calls = child_calls = 0;

	memset(mmio, 0, sizeof(mmio));
	mmio[RSC_DRV_ID / 4] = 3U << MAJOR_VER_SHIFT;
	mmio[0x04 / 4] = 1U << DRV_HW_SOLVER_SHIFT;
	mmio[0x0c / 4] = (16U << DRV_NCPT_SHIFT) | (7U << (DRV_NUM_TCS_SHIFT * id));
}

static int execute_probe(void)
{
	if (setjmp(null_device))
		return NULL_DEVICE_TRAP;
	return rpmh_rsc_probe(&pdev);
}

static void teardown(void)
{
	free(diagnostic_alloc);
	free(driver_alloc);
	diagnostic_alloc = NULL;
	driver_alloc = NULL;
}

static void verify_success(bool diagnostic)
{
	assert(execute_probe() == 0);
	assert(irq_calls == 1 && child_calls == 1);
	assert(alloc_calls == (diagnostic ? 2U : 1U));
	assert(diagnostic_markers == (diagnostic ? 1U : 0U));
	assert(pdev.dev.data == driver_alloc && driver_alloc->dev == &pdev.dev);
}

int main(int argc, char **argv)
{
	bool before;

	assert(argc == 2 && (!strcmp(argv[1], "before") || !strcmp(argv[1], "after")));
	before = !strcmp(argv[1], "before");
	reset(true, true, true, 2, "apps_rsc", 3);
	if (before) {
		assert(execute_probe() == NULL_DEVICE_TRAP);
		assert(alloc_calls == 2 && !diagnostic_markers && !irq_calls && !child_calls);
		assert(driver_alloc->tcs[ACTIVE_TCS].mask == 7);
		assert(driver_alloc->dev == NULL && !pdev.dev.data);
		puts("PASS before: actual Salami apps_rsc probe passes NULL to its second devm_kzalloc, before IRQ registration");
	} else {
		verify_success(true);
		assert(driver_alloc->tcs[ACTIVE_TCS].mask == 7);
		assert(driver_alloc->salami_mm_addr[0] == 0x50030);
		assert(driver_alloc->salami_mm_addr[1] == 0x50034);
		assert(driver_alloc->mm_boot->addr[MM_BOOT_MMCX] == 0x30080);
		puts("PASS after: the diagnostic allocator receives the actual platform device, emits its marker, and completes the probe");
	}
	teardown();

	reset(true, false, true, 2, "apps_rsc", 3);
	verify_success(false);
	assert(driver_alloc->salami_mm_addr[0] == 0x50030);
	teardown();
	reset(false, true, true, 2, "apps_rsc", 3);
	verify_success(false);
	assert(!driver_alloc->salami_mm_addr[0]);
	teardown();
	reset(true, true, true, 1, "apps_rsc", 3);
	verify_success(false);
	teardown();
	reset(true, true, true, 2, "other_rsc", 3);
	verify_success(false);
	teardown();
	reset(true, true, true, 2, "apps_rsc", 0);
	verify_success(false);
	teardown();
	puts("PASS control paths: diagnostic disabled, non-Salami, DRV ID mismatch, label mismatch, no active TCS");

	if (!before) {
		reset(true, true, false, 2, "apps_rsc", 3);
		verify_success(true);
		assert(!driver_alloc->salami_mm_addr[0]);
		teardown();

		reset(true, true, true, 2, "apps_rsc", 3);
		fail_diagnostic = true;
		assert(execute_probe() == 0);
		assert(alloc_calls == 2 && !diagnostic_markers && !driver_alloc->mm_boot);
		assert(irq_calls == 1 && child_calls == 1);
		teardown();
		puts("PASS after: diagnostic-only mode and recoverable diagnostic allocation failure");
	}
	return 0;
}
