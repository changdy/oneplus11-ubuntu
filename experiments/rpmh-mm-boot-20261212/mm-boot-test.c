// SPDX-License-Identifier: GPL-2.0-only
/* The included implementation is taken from the patched rpmh-rsc.c. */
#include <assert.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef uint32_t u32;
typedef unsigned long long u64;
#define __ro_after_init
#define __init
#define early_param(name, fn) static int (* const setup)(char *) = fn
#define READ_ONCE(x) (x)
#define WRITE_ONCE(x, v) ((x) = (v))
#define BIT(i) (1UL << (i))
#define for_each_set_bit(i, ptr, n) \
	for ((i) = 0; (i) < (n); (i)++) if (*(ptr) & BIT(i))
#define MAX_TCS_NR 12
#define MAX_CMDS_PER_TCS 16
#define ACTIVE_TCS 0
#define GFP_KERNEL 0
#define CMD_STATUS_ISSUED BIT(8)
#define CMD_STATUS_COMPL BIT(16)

enum {
	RSC_DRV_IRQ_STATUS,
	RSC_DRV_IRQ_ENABLE,
	RSC_DRV_CONTROL,
	RSC_DRV_STATUS,
	RSC_DRV_CMD_ENABLE,
	RSC_DRV_CMD_ADDR,
	RSC_DRV_CMD_DATA,
	RSC_DRV_CMD_MSGID,
	RSC_DRV_CMD_STATUS,
};

struct tcs_cmd {
	u32 addr, data, wait;
};
struct tcs_request {
	bool is_read, wait_for_compl;
	int num_cmds;
	struct tcs_cmd *cmds;
};
struct tcs_group {
	u32 mask;
};
struct rsc_drv {
	struct mm_boot_diag *mm_boot;
	unsigned long tcs_in_use[1];
	int lock, id;
	u32 *tcs_base, *regs;
	struct tcs_group tcs[1];
	const struct tcs_request *req[MAX_TCS_NR];
	const char *name;
	void *dev;
};
static const struct { const char *comm; } task = { "fixture" }, *current = &task;
#define task_pid_nr(task) ((void)(task), 42)

static u32 slots[MAX_TCS_NR][RSC_DRV_CMD_ENABLE + 1];
static u32 cmds[MAX_TCS_NR][MAX_CMDS_PER_TCS][RSC_DRV_CMD_STATUS + 1];
static unsigned int reads;
static unsigned int logs;
static char log_data[8192];
static bool salami, locked;
static u64 now;

static u64 ktime_get_ns(void) { return ++now; }

static void spin_lock_irq(int *lock)
{
	assert(!*lock && !locked);
	*lock = 1;
	locked = true;
}

static void spin_unlock_irq(int *lock)
{
	assert(*lock && locked);
	*lock = 0;
	locked = false;
}

static void log_line(void *dev, const char *fmt, ...)
{
	va_list args;
	size_t used = strlen(log_data);
	int written;

	(void)dev;
	assert(!locked);
	va_start(args, fmt);
	written = vsnprintf(log_data + used, sizeof(log_data) - used, fmt, args);
	va_end(args);
	assert(written > 0 && (size_t)written < sizeof(log_data) - used);
	logs++;
}
#define dev_warn log_line
#define dev_info log_line

static u32 readl_relaxed(const u32 *addr)
{
	reads++;
	return *addr;
}

static u32 read_tcs_reg(struct rsc_drv *drv, u32 reg, int id)
{
	(void)drv;
	return readl_relaxed(&slots[id][reg]);
}

static u32 read_tcs_cmd(struct rsc_drv *drv, u32 reg, int id, int idx)
{
	(void)drv;
	return readl_relaxed(&cmds[id][idx][reg]);
}

static const struct tcs_request *get_req_from_tcs(struct rsc_drv *drv, int id)
{
	return drv->req[id];
}

static bool of_machine_is_compatible(const char *compatible)
{
	assert(!strcmp(compatible, "oneplus,salami"));
	return salami;
}

static void *devm_kzalloc(void *dev, size_t size, int flag)
{
	(void)dev;
	(void)flag;
	return calloc(1, size);
}

static int kstrtobool(const char *value, bool *result)
{
	if (!value || (strcmp(value, "1") && strcmp(value, "0")))
		return -1;
	*result = !strcmp(value, "1");
	return 0;
}

#include "mm-implementation.h"

static unsigned long finish(struct rsc_drv *drv, int id, const struct tcs_request *req)
{
	struct mm_boot_vote done[MM_BOOT_COUNT] = {};
	unsigned long first;
	int res;

	mm_boot_read_done(drv, id, req, done);
	spin_lock_irq(&drv->lock);
	first = mm_boot_save_done(drv, done);
	spin_unlock_irq(&drv->lock);
	for_each_set_bit(res, &first, MM_BOOT_COUNT)
		mm_boot_print_vote(drv, "first-ack", res, &done[res]);
	return first;
}

int main(void)
{
	u32 registers[] = {0, 7};
	u32 offsets[] = {0, 1, 2, 3, 4, 5, 6, 7, 8};
	struct rsc_drv drv = { .id = 2, .name = "apps_rsc", .tcs = {{7}},
			       .tcs_base = registers, .regs = offsets };
	struct tcs_cmd rail = { 0x30080, 5, 1 };
	struct tcs_cmd mm0 = { 0x50030, 0x60003fff, 1 };
	struct tcs_cmd mm1 = { 0x50034, 0x60000001, 1 };
	struct tcs_cmd unrelated = { 0x5004c, 0x60000001, 1 };
	struct tcs_request supply = { .num_cmds = 1, .cmds = &rail };
	struct tcs_request display = { .num_cmds = 1, .cmds = &mm0 };
	struct tcs_request video = { .num_cmds = 1, .cmds = &mm1 };
	struct tcs_request qup = { .num_cmds = 1, .cmds = &unrelated };
	struct mm_boot_diag *diag;
	unsigned int reads_before, logs_before;

	salami = true;
	mm_boot_probe(&drv);
	mm_boot_publish(&drv, 0, &video);
	assert(!finish(&drv, 0, &video));
	rpmh_rsc_report_mm_timeout(&drv, &video);
	assert(!drv.mm_boot && !reads && !logs);

	assert(setup("invalid"));
	assert(!setup("1"));
	salami = false;
	mm_boot_probe(&drv);
	assert(!drv.mm_boot && !reads);
	salami = true;
	drv.id = 1;
	mm_boot_probe(&drv);
	assert(!drv.mm_boot && !reads);
	drv.id = 2;
	mm_boot_probe(&drv);
	assert(drv.mm_boot && reads == 11 && logs == 4);
	diag = drv.mm_boot;

	mm_boot_publish(&drv, 0, &qup);
	reads_before = reads;
	assert(!finish(&drv, 0, &qup) && reads == reads_before);
	rpmh_rsc_report_mm_timeout(&drv, &qup);
	assert(!diag->reported);

	cmds[0][0][RSC_DRV_CMD_STATUS] = 0x10101;
	mm_boot_publish(&drv, 0, &supply);
	assert(finish(&drv, 0, &supply) == BIT(MM_BOOT_MMCX));
	mm_boot_publish(&drv, 0, &video);
	assert(finish(&drv, 0, &video) == BIT(MM_BOOT_MM1));
	mm_boot_publish(&drv, 0, &display);
	assert(finish(&drv, 0, &display) == BIT(MM_BOOT_MM0));
	assert(strstr(log_data, "first-ack addr=0x50034"));

	rail.data = 1;
	rail.wait = 0;
	cmds[0][0][RSC_DRV_CMD_STATUS] = 0x101;
	mm_boot_publish(&drv, 0, &supply);
	assert(!finish(&drv, 0, &supply));
	assert(diag->last_mmcx.data == 1 && !diag->last_mmcx.rr && diag->last_mmcx.irq_ns);
	assert(diag->last_ack[MM_BOOT_MMCX].data == 5);

	mm_boot_publish(&drv, 1, &video);
	rail.data = 5;
	rail.wait = 1;
	mm_boot_publish(&drv, 0, &supply);
	assert(diag->slots[1].prior_mmcx.data == 1);
	assert(diag->slots[1].prior_ack[MM_BOOT_MM1].data == mm1.data);
	assert(!diag->slots[1].irq_ns);

	/* The exact timed-out owner is in slot 1. Other active slots coexist. */
	drv.tcs_in_use[0] = BIT(0) | BIT(1);
	drv.req[0] = &supply;
	drv.req[1] = &video;
	slots[1][RSC_DRV_CMD_ENABLE] = 1;
	cmds[1][0][RSC_DRV_CMD_ADDR] = mm1.addr;
	cmds[1][0][RSC_DRV_CMD_DATA] = mm1.data;
	cmds[1][0][RSC_DRV_CMD_MSGID] = 0x10108;
	cmds[1][0][RSC_DRV_CMD_STATUS] = 0x101;
	rpmh_rsc_report_mm_timeout(&drv, &video);
	assert(diag->reported && strstr(log_data, "slot=1 in-use=0x3 rsc=0/0 irq_ns=0/0"));
	assert(strstr(log_data, "registers cmd=0 addr=0x50034 data=0x60000001 msgid=0x10108 status=0x101"));
	assert(strstr(log_data, "prior-mmcx-submit addr=0x30080"));
	logs_before = logs;
	reads_before = reads;
	rpmh_rsc_report_mm_timeout(&drv, &video);
	assert(logs == logs_before && reads == reads_before);
	assert(drv.tcs_in_use[0] == (BIT(0) | BIT(1)) && slots[1][RSC_DRV_CMD_ENABLE] == 1);

	/* RSC reached the CPU, but did not supply the command's complete bit. */
	assert(!finish(&drv, 1, &video) && diag->slots[1].irq_ns);
	assert(diag->last_ack[MM_BOOT_MM1].publish_ns < diag->slots[1].publish_ns);
	diag->reported = false;
	registers[RSC_DRV_IRQ_STATUS] = BIT(1);
	rpmh_rsc_report_mm_timeout(&drv, &video);
	assert(strstr(log_data, "rsc=0x2/0x2 irq_ns="));
	diag->reported = false;
	drv.tcs_in_use[0] = BIT(0);
	rpmh_rsc_report_mm_timeout(&drv, &video);
	assert(strstr(log_data, "slot=-1") && strstr(log_data, "last-ack addr=0x50034"));
	free(diag);
	puts("PASS: opt-in scope, first and prior acknowledgements, async MMCX, owner lookup, IRQ markers and once-only readout");
	return 0;
}
