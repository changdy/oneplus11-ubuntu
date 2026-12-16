// SPDX-License-Identifier: GPL-2.0-only
// ARM64 userspace fixture for test-phb110-rpmh-timeout.sh.
#include <assert.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
typedef unsigned int u32;
enum { ACTIVE_TCS, RSC_DRV_CMD_ENABLE, RSC_DRV_CMD_STATUS, RSC_DRV_IRQ_STATUS };
enum irqchip_irq_state { IRQCHIP_STATE_PENDING, IRQCHIP_STATE_ACTIVE, IRQCHIP_STATE_MASKED };
struct tcs_cmd { u32 addr; bool wait; };
struct tcs_request { int num_cmds; struct tcs_cmd cmds[2]; bool wait_for_compl; };
struct rpmh_request { struct tcs_request msg; };
struct tcs_group { int offset, num_tcs; struct tcs_request *req[3]; };
struct rsc_drv {
	struct tcs_group tcs[1];
	u32 salami_mm_addr[2], regs[4], tcs_base[1];
	unsigned long tcs_in_use, tcs_stalled;
	int irq, mm_boot;
};
struct mm_boot_sample { int unused; };
struct cpumask { int cpu; };
static struct cpumask route;
static struct { unsigned long irqs_sum; u32 softirqs[1]; } stats = {101, {7}};
static int pending, locked, wakes;
static u32 cmd_status, mock_after;
static char record[512];

#define nr_cpu_ids 8
#define cpu_possible(n) ((n) < nr_cpu_ids)
#define irq_get_effective_affinity_mask(n) (&route)
#define cpumask_first(m) ((m)->cpu)
#define BLOCK_SOFTIRQ 0
#define kstat_cpu(n) stats
#define kstat_irqs_cpu(i, c) 47U
#define READ_ONCE(x) (x)
#define BIT(n) (1UL << (n))
#define test_bit(n, bits) ((bits) & BIT(n))
#define set_bit(n, bits) ((bits) |= BIT(n))
#define spin_lock_irq(p) do { assert(!locked); locked = 1; } while (0)
#define spin_unlock_irq(p) do { assert(locked); locked = 0; } while (0)
#define wake_up(p) (++wakes)
#define mm_boot_capture_timeout(d, s, n, i, sample) ((void)(sample), NULL)
#define mm_boot_print_timeout(...) assert(0)
#define read_tcs_reg(...) 3
#define read_tcs_cmd(...) cmd_status
#define readl_relaxed(p) (locked ? *(p) : mock_after)
#define dev_warn_ratelimited(dev, ...) snprintf(record, sizeof(record), __VA_ARGS__)

static int irq_get_irqchip_state(int irq, enum irqchip_irq_state which, bool *value)
{
	assert(irq == 14 && !locked);
	if (pending < 0)
		return pending;
	*value = which == IRQCHIP_STATE_PENDING && pending;
	return 0;
}

#include "rsc.h"

int main(void)
{
	struct rpmh_request mc = { .msg = {2, {{0x50000}, {0x50068}}, true} };
	struct rpmh_request mm = { .msg = {1, {{0x50030}}, true} };
	struct rpmh_request *sent[] = {&mc};
	struct rsc_drv d = { .irq = 14, .tcs_in_use = 1, .salami_mm_addr = {0x50030, 0x50034},
		.tcs = {{0, 3, {&mc.msg}}}, .tcs_base = {1} };

	cmd_status = 0x10101;
	pending = mock_after = 1;
	rpmh_rsc_batch_timeout(&d, sent, 1);
	puts(record);
	assert(strstr(record, "batch slots=0x1 addr=0x50000 rsc=0x1/0x1 irq=14 cpu=0 pending=1"));
	assert(d.tcs_in_use == 1 && !d.tcs_stalled && !wakes);

	// Simulate a racing IRQ and a second slot owned by an unrelated batch.
	d.tcs_in_use = 3;
	d.tcs[0].req[1] = &mm.msg;
	route.cpu = 1;
	pending = mock_after = 0;
	cmd_status = 0x101;
	rpmh_rsc_batch_timeout(&d, sent, 1);
	puts(record);
	assert(strstr(record, "slots=0x1 addr=0x50000 rsc=0x1/0 irq=14 cpu=1 pending=0"));
	assert(!d.tcs_stalled && !wakes);

	// Only the real owner can mark an unacknowledged MM0 command stalled.
	sent[0] = &mm;
	d.tcs_base[0] = 0;
	rpmh_rsc_batch_timeout(&d, sent, 1);
	puts(record);
	assert(strstr(record, "slots=0x2 addr=0x50030 rsc=0/0"));
	assert(d.tcs_stalled == 2 && wakes == 1);

	pending = -22;
	rpmh_rsc_batch_timeout(&d, sent, 1);
	assert(strstr(record, "slots=0 addr=0 ") && strstr(record, "pending=-22 active=-22 masked=-22"));
	route.cpu = nr_cpu_ids;
	record[0] = 0;
	rpmh_rsc_batch_timeout(&d, sent, 1);
	assert(!record[0] && !locked && wakes == 1 && d.tcs_in_use == 3 && d.tcs_stalled == 2);
	puts("PASS completed MC0/ACV, racing IRQ, ownership, MM0 guard, unavailable IRQ state/CPU");
}
