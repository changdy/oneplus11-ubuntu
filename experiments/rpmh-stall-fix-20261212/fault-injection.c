/* SPDX-License-Identifier: GPL-2.0 */
#include <assert.h>
#include <errno.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef uint32_t u32;
typedef int irqreturn_t;
enum { ACTIVE_TCS, SLEEP_TCS, WAKE_TCS, CONTROL_TCS, TCS_TYPE_NR };
enum rpmh_state { RPMH_SLEEP_STATE, RPMH_WAKE_ONLY_STATE, RPMH_ACTIVE_ONLY_STATE };
enum {
	RSC_DRV_IRQ_STATUS, RSC_DRV_IRQ_CLEAR, RSC_DRV_IRQ_ENABLE,
	RSC_DRV_CONTROL, RSC_DRV_CMD_ENABLE, RSC_DRV_CMD_RESP_DATA,
	RSC_DRV_CMD_MSGID, RSC_DRV_CMD_ADDR, RSC_DRV_CMD_DATA, RSC_DRV_CMD_STATUS,
	REG_COUNT
};
enum { MAX_TCS_PER_TYPE = 3, MAX_TCS_NR = 12, MAX_RPMH_PAYLOAD = 16,
       MAX_CMDS_PER_TCS = 16, IRQ_HANDLED = 1 };
enum { MM0 = 0x50030, MM1 = 0x50034, SH1 = 0x50008, GPU = 0x500d0 };
enum fault { NO_FAULT, STUCK_RESPONSE, ACK_NO_IRQ, NOT_ISSUED };
#define BIT(i) (1UL << (i))
#define BITS_PER_TYPE(type) (8 * sizeof(type))
#define ERR_PTR(err) ((void *)(intptr_t)(err))
#define PTR_ERR(ptr) ((int)(intptr_t)(ptr))
#define IS_ERR(ptr) ((uintptr_t)(ptr) >= (uintptr_t)-4095)
#define container_of(ptr, type, member) \
	((type *)((char *)(ptr) - offsetof(type, member)))
#define GFP_ATOMIC 0
#define kzalloc_objs(obj, count, gfp) calloc((count), sizeof(obj))
#define kzalloc_obj(obj, gfp) calloc(1, sizeof(obj))
#define kfree free
#define msecs_to_jiffies(ms) (ms)
#define max_t(type, a, b) ((type)(a) > (type)(b) ? (type)(a) : (type)(b))
#define for_each_set_bit_from(bit, set, count) \
	for (; (unsigned)(bit) < (count); ++(bit)) if (test_bit((bit), (set)))
#define for_each_set_bit(bit, set, count) \
	for ((bit) = 0; (unsigned)(bit) < (count); ++(bit)) if (test_bit((bit), (set)))

struct device { struct device *parent; void *private; };
struct tcs_cmd { u32 addr, data; bool wait; };
struct tcs_request { enum rpmh_state state; struct tcs_cmd *cmds; u32 num_cmds;
		     bool wait_for_compl, is_read; };
struct completion { bool done; };
struct rpmh_request { struct tcs_request msg; struct tcs_cmd cmd[MAX_RPMH_PAYLOAD];
		      struct completion completion; const struct device *dev; int refcnt; };
struct rpmh_ctrlr { int dummy; };
struct rsc_drv;
struct tcs_group { struct rsc_drv *drv; int offset, num_tcs, ncpt, type;
		   u32 mask; const struct tcs_request *req[MAX_TCS_PER_TYPE]; };
struct rsc_drv {
	struct rpmh_ctrlr client;
	struct tcs_group tcs[TCS_TYPE_NR];
	unsigned long tcs_in_use[1], tcs_stalled[1];
	u32 salami_mm_addr[2], *regs;
	void *tcs_base;
	struct device *dev;
	int lock, tcs_wait;
	bool tcs_wait_reported;
	u32 irq_regs[REG_COUNT];
	u32 tcs_regs[MAX_TCS_NR][REG_COUNT];
	u32 cmd_regs[MAX_TCS_NR][MAX_CMDS_PER_TCS][REG_COUNT];
};

struct icc_node { int dummy; };
struct icc_req { struct icc_node *node; u32 avg_bw, peak_bw; };
struct icc_path { struct icc_req reqs[1]; size_t num_nodes; };

static struct rsc_drv controller;
static struct device rsc_device, consumer;
static u32 offsets[REG_COUNT], fault_addr;
static enum fault injected_fault;
static unsigned long jiffies;
static int submitted, freed, live, completions, warnings, reports, wakes, icc_bw_lock;
static int icc_rollback_result, icc_applies;
static void (*on_wait)(void);

static void set_bit(int n, unsigned long *word) { *word |= BIT(n); }
static void clear_bit(int n, unsigned long *word) { *word &= ~BIT(n); }
static bool test_bit(int n, const unsigned long *word) { return *word & BIT(n); }
static int find_next_zero_bit(const unsigned long *bits, int max, int start)
{
	while (start < max && test_bit(start, bits))
		start++;
	return start;
}

static void spin_lock(int *lock) { assert((*lock)++ == 0); }
static void spin_unlock(int *lock) { assert((*lock)-- == 1); }
#define spin_lock_irq spin_lock
#define spin_unlock_irq spin_unlock
#define mutex_lock spin_lock
#define mutex_unlock spin_unlock
static void wake_up(int *wait) { ++wakes; }
static void *dev_get_drvdata(const struct device *dev) { return dev->private; }
static void might_sleep(void) { assert(!controller.lock); }
static bool warn_on(bool condition)
{
	warnings += condition;
	return condition;
}
#define WARN_ON warn_on
#define dev_warn_ratelimited(dev, fmt, ...) do { if (false) printf(fmt, __VA_ARGS__); ++reports; } while (0)
#define pr_err(fmt, ...) do {} while (0)
#define pr_debug(fmt, ...) do {} while (0)
#define trace_rpmh_tx_done(...) do {} while (0)
#define trace_rpmh_send_msg(...) do {} while (0)
#define trace_icc_set_bw(...) do {} while (0)
#define trace_icc_set_bw_end(...) do {} while (0)
static void init_completion(struct completion *comp) { comp->done = false; }
static void complete(struct completion *comp) { assert(!comp->done); comp->done = true; completions++; }
static void refcount_set(int *ref, int value) { *ref = value; live++; }
static void refcount_inc(int *ref) { assert(*ref > 0); ++*ref; }
static bool refcount_dec_and_test(int *ref)
{
	assert(*ref > 0);
	if (--*ref)
		return false;
	live--;
	freed++;
	return true;
}

static bool cmd_db_match_resource_addr(u32 lhs, u32 rhs)
{
	return lhs == rhs || ((lhs >> 16) == 4 && (lhs >> 4) == (rhs >> 4));
}

static u32 readl_relaxed(const u32 *ptr) { return *ptr; }
#define readl readl_relaxed
static void writel_relaxed(u32 value, u32 *ptr)
{
	if (ptr == &controller.irq_regs[RSC_DRV_IRQ_CLEAR])
		controller.irq_regs[RSC_DRV_IRQ_STATUS] &= ~value;
	else
		*ptr = value;
}

static u32 read_tcs_reg(struct rsc_drv *drv, u32 reg, int slot)
{
	return drv->tcs_regs[slot][reg / sizeof(u32)];
}

static u32 read_tcs_cmd(struct rsc_drv *drv, u32 reg, int slot, int cmd)
{
	return drv->cmd_regs[slot][cmd][reg / sizeof(u32)];
}

static void write_tcs_cmd(struct rsc_drv *drv, u32 reg, int slot, int cmd, u32 value)
{
	drv->cmd_regs[slot][cmd][reg / sizeof(u32)] = value;
}

static void write_tcs_reg(struct rsc_drv *drv, u32 offset, int slot, u32 value);
#define write_tcs_reg_sync write_tcs_reg

static void report_tcs_wait(struct rsc_drv *drv, const struct tcs_group *tcs,
			    const struct tcs_request *msg, unsigned long in_use)
{
	assert(!drv->lock);
}

static void run_wait_hook(void)
{
	void (*hook)(void) = on_wait;

	on_wait = NULL;
	if (hook)
		hook();
}

#define wait_event_lock_irq_timeout(queue, condition, lock, timeout) \
	({ long remaining = (timeout); \
	   if (!(condition) && remaining) { \
		spin_unlock(&(lock)); \
		run_wait_hook(); \
		spin_lock(&(lock)); \
		if (!(condition)) { jiffies += remaining; remaining = 0; } \
	   } else if (remaining == 0 && (condition)) { remaining = 1; } \
	   remaining; })

static unsigned long wait_for_completion_timeout(struct completion *comp,
						 unsigned long ticks);
static void aggregate_requests(struct icc_node *node) {}
static int apply_constraints(struct icc_path *path);

#include "rpmh-under-test.h"

static void write_tcs_reg(struct rsc_drv *drv, u32 offset, int slot, u32 value)
{
	u32 reg = offset / sizeof(u32);
	bool ack = true;

	drv->tcs_regs[slot][reg] = value;
	if (reg != RSC_DRV_CONTROL || !(value & TCS_AMC_MODE_TRIGGER))
		return;
	submitted++;
	for (int j = 0; j < MAX_CMDS_PER_TCS; j++) {
		u32 *cmd = drv->cmd_regs[slot][j];

		if (!(drv->tcs_regs[slot][RSC_DRV_CMD_ENABLE] & BIT(j)))
			continue;
		cmd[RSC_DRV_CMD_STATUS] = CMD_STATUS_ISSUED | CMD_STATUS_COMPL;
		if (cmd[RSC_DRV_CMD_ADDR] != fault_addr || injected_fault == NO_FAULT)
			continue;
		ack = false;
		if (injected_fault == STUCK_RESPONSE)
			cmd[RSC_DRV_CMD_STATUS] = CMD_STATUS_ISSUED;
		else if (injected_fault == NOT_ISSUED)
			cmd[RSC_DRV_CMD_STATUS] = 0;
	}
	if (ack)
		drv->irq_regs[RSC_DRV_IRQ_STATUS] |= BIT(slot);
}

static void deliver_irq(void)
{
	if (controller.irq_regs[RSC_DRV_IRQ_STATUS])
		tcs_tx_done(0, &controller);
}

static unsigned long wait_for_completion_timeout(struct completion *comp,
						 unsigned long ticks)
{
	deliver_irq();
	if (comp->done)
		return ticks ? ticks : 1;
	jiffies += ticks;
	return 0;
}

static int apply_constraints(struct icc_path *path)
{
	const struct tcs_cmd vote[] = {
		{ .addr = SH1 },
		{ .addr = fault_addr, .data = path->reqs[0].peak_bw, .wait = true },
	};
	u32 n[] = { path->reqs[0].peak_bw ? 2 : 1 };
	int ret = rpmh_write_batch_active(&consumer, vote, n, 1);

	if (++icc_applies == 2)
		icc_rollback_result = ret;
	return ret;
}

static void reset_fixture(bool enabled, u32 addr, enum fault fault)
{
	assert(!live);
	memset(&controller, 0, sizeof(controller));
	rsc_device = (struct device){ .private = &controller };
	consumer = (struct device){ .parent = &rsc_device };
	for (unsigned int i = 0; i < REG_COUNT; i++)
		offsets[i] = i * sizeof(u32);
	controller.tcs[ACTIVE_TCS] = (struct tcs_group){
		.drv = &controller, .num_tcs = 3, .ncpt = 16, .mask = 7,
	};
	controller.regs = offsets;
	controller.dev = &rsc_device;
	controller.tcs_base = controller.irq_regs;
	if (enabled) {
		controller.salami_mm_addr[0] = MM0;
		controller.salami_mm_addr[1] = MM1;
	}

	fault_addr = addr;
	injected_fault = fault;
	jiffies = submitted = freed = completions = warnings = reports = wakes = 0;
	icc_applies = icc_rollback_result = 0;
}

static int single_cmd(u32 addr)
{
	struct tcs_cmd cmd = { .addr = addr, .wait = true };
	u32 n = 1;

	return rpmh_write_batch_active(&consumer, &cmd, &n, 1);
}

static void late_irq(void)
{
	assert(controller.tcs_in_use[0] == BIT(0));
	for (int j = 0; j < MAX_CMDS_PER_TCS; j++)
		controller.cmd_regs[0][j][RSC_DRV_CMD_STATUS] |= CMD_STATUS_COMPL;
	controller.irq_regs[RSC_DRV_IRQ_STATUS] = BIT(0);
	deliver_irq();
	assert(!live && !controller.tcs_stalled[0] && !controller.tcs_in_use[0]);
	assert(!controller.tcs_regs[0][RSC_DRV_CMD_ENABLE]);
	assert(!controller.irq_regs[RSC_DRV_IRQ_STATUS]);
	injected_fault = NO_FAULT;
}

static void exercise_icc_rollback(u32 addr)
{
	struct icc_path path = { .num_nodes = 1 };
	const struct tcs_cmd retry[] = { { .addr = GPU }, { .addr = SH1 } };
	u32 chunks[] = { 1, 1 };

	reset_fixture(true, addr, STUCK_RESPONSE);
	assert(icc_set_bw(&path, 0, 400000) == -ETIMEDOUT);
	assert(path.reqs[0].peak_bw == 0 && !icc_bw_lock);
	assert(icc_applies == 2 && icc_rollback_result == -ETIMEDOUT);
	assert(jiffies == 10000 && submitted == 1 && live == 1 && !completions);
	assert(reports == 1 && warnings == 1 && controller.tcs_stalled[0] == BIT(0));
	for (int i = 0; i < 20; i++)
		assert(rpmh_write_batch_active(&consumer, retry, chunks, 2) == -ETIMEDOUT);
	assert(jiffies == 10000 && submitted == 1 && live == 1 && !completions);
	assert(single_cmd(GPU) == 0);
	assert(jiffies == 10000 && submitted == 2 && live == 1 && completions == 1);
	assert(controller.tcs_in_use[0] == BIT(0));
	late_irq();
	assert(completions == 2 && freed == 43);
	assert(single_cmd(SH1) == 0 && single_cmd(addr) == 0);
	assert(jiffies == 10000 && !live && submitted == 4 && completions == 4);
	printf("PASS %#x: one 10000 ms wait, ICC software rollback, 20 immediate two-chunk failures, unrelated success, late IRQ frees request, retries succeed\n",
	       addr);
}

static void no_guard(bool enabled, u32 addr, enum fault fault, bool wait)
{
	const struct tcs_cmd original[] = { { .addr = SH1 }, { .addr = addr, .wait = wait } };
	u32 count = 2;

	reset_fixture(enabled, addr, fault);
	assert(rpmh_write_batch_active(&consumer, original, &count, 1) == -ETIMEDOUT);
	assert(jiffies == 10000 && !reports && !controller.tcs_stalled[0]);
	assert(single_cmd(SH1) == -ETIMEDOUT);
	assert(jiffies == 20000 && submitted == 1 && live == 1);
	late_irq();
}

static void mark_during_wait(void)
{
	struct rpmh_request *sent = container_of(controller.tcs[ACTIVE_TCS].req[0],
						 struct rpmh_request, msg);
	rpmh_rsc_batch_timeout(&controller, &sent, 1);
	assert(controller.tcs_stalled[0] == BIT(0));
}

static void exercise_racing_claim(void)
{
	const struct tcs_cmd cmds[] = { { .addr = MM1, .wait = true }, { .addr = SH1 } };
	static const struct tcs_cmd conflict = { .addr = SH1 };
	struct rpmh_request *owner, *racer;

	reset_fixture(true, MM1, STUCK_RESPONSE);
	owner = rpmh_alloc_req(&consumer, RPMH_ACTIVE_ONLY_STATE, cmds, 2, false, false);
	racer = rpmh_alloc_req(&consumer, RPMH_ACTIVE_ONLY_STATE, &conflict, 1, false, false);
	assert(rpmh_rsc_send_data(&controller, &owner->msg, true) == 0);
	on_wait = mark_during_wait;
	assert(rpmh_rsc_send_data(&controller, &racer->msg, true) == -ETIMEDOUT);
	rpmh_put_req(racer);
	assert(!jiffies && !on_wait && wakes == 1 && submitted == 1 && live == 1);
	assert(!owner->completion.done);
	late_irq();
	printf("PASS queued claim: mark wakes waiter and terminates overlap before MMIO submission\n");
}

static void unrelated_slot_ownership(void)
{
	struct rpmh_request *owner, *wrong;
	const struct tcs_cmd mm = { .addr = MM0, .wait = true };

	reset_fixture(true, MM0, STUCK_RESPONSE);
	owner = rpmh_alloc_req(&consumer, RPMH_ACTIVE_ONLY_STATE, &mm, 1, false, false);
	wrong = rpmh_alloc_req(&consumer, RPMH_ACTIVE_ONLY_STATE, &mm, 1, false, false);
	assert(rpmh_rsc_send_data(&controller, &owner->msg, true) == 0);
	rpmh_rsc_batch_timeout(&controller, &wrong, 1);
	assert(!controller.tcs_stalled[0] && !reports);
	rpmh_put_req(wrong);
	late_irq();
	printf("PASS slot identity: an unsent request with the same payload cannot mark its owner\n");
}

int main(void)
{
	exercise_icc_rollback(MM0);
	exercise_icc_rollback(MM1);
	no_guard(false, MM0, STUCK_RESPONSE, true);
	no_guard(true, GPU, STUCK_RESPONSE, true);
	no_guard(true, MM1, ACK_NO_IRQ, true);
	no_guard(true, MM0, NOT_ISSUED, true);
	no_guard(true, MM1, STUCK_RESPONSE, false);
	printf("PASS baseline claim deadline for opt-out, non-MM, ACK already complete, command not issued and no RR\n");
	exercise_racing_claim();
	unrelated_slot_ownership();
	return 0;
}
