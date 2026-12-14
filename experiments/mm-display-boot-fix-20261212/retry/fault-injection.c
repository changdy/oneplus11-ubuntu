#include <assert.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define EPROBE_DEFER 517
#define BIT(x) (1UL << (x))
#define BITS_PER_TYPE(type) (8 * sizeof(type))
#define MAX_TCS_NR 32
#define for_each_set_bit(i, mask, len) \
	for ((i) = 0; (i) < (len); (i)++) if (*(mask) & BIT(i))
#define WARN_ON(x) (x)
#define ARRAY_SIZE(a) (sizeof(a) / sizeof(*(a)))

typedef uint32_t u32;
typedef int irqreturn_t;
enum { IRQ_HANDLED = 1, TCS_TYPE_NR = 2 };
enum { ACTIVE_TCS = 0, MM_BOOT_COUNT = 3 };
enum { RSC_DRV_IRQ_STATUS, RSC_DRV_IRQ_CLEAR, RSC_DRV_CMD_ENABLE,
       RSC_DRV_CMD_RESP_DATA, RSC_DRV_CMD_MSGID, RSC_DRV_CMD_STATUS };

struct list_head { struct list_head *next, *prev; };
struct work_struct { void (*fn)(struct work_struct *); bool queued; };
struct device_driver { int unused; };
struct device;
struct device_private {
	struct device *device;
	struct list_head deferred_probe;
	char *deferred_probe_reason;
};
struct device { struct device_private *p; unsigned refs, attempts; bool bound; };

struct tcs_cmd { u32 addr, data; bool wait; };
struct tcs_request { int num_cmds; bool wait_for_compl, is_read; struct tcs_cmd *cmds; };
struct rpmh_request { struct tcs_request msg; };
struct tcs_group { unsigned long mask; int offset, num_tcs; const struct tcs_request *req[2]; };
struct rsc_drv {
	struct tcs_group tcs[TCS_TYPE_NR];
	u32 salami_mm_addr[2];
	unsigned salami_mm_probe_retries;
	struct device *dev;
	const int *regs;
	u32 *tcs_base;
	unsigned long tcs_stalled[1], tcs_in_use[1];
	int lock, tcs_wait;
	void *mm_boot;
};
struct mm_boot_vote { int unused; };
struct mm_boot_sample { int unused; };

static struct list_head deferred_probe_pending_list, deferred_probe_active_list;
static int deferred_probe_mutex, probe_waitqueue, probe_count, deferred_trigger_count;
static const int workqueue;
static const int *system_dfl_wq = &workqueue;
static bool driver_deferred_probe_enable, defer_all_probes, in_irq;
static bool salami_mm_late_probe_retry;
static struct work_struct *queue[8];
static unsigned queue_len, queue_from_irq, rpmh_callbacks, new_votes;
static unsigned now_ms, first_deadline_ms, retry_vote_ms;
static unsigned irq_slot;
static struct rsc_drv rsc;
static struct device dev;
static struct device_private private;
static struct device_driver driver;
static const u32 mm_addr[] = { 0x50030, 0x50034 };
static const u32 shared_addr[] = { 0x50028, 0x50008, 0x60000 };
static const int regs[] = { 0, 1, 2, 3, 4, 5 };
static u32 io[2], enabled[2], statuses[2][4], msgids[2][4];
static struct rpmh_request requests[2];
static struct tcs_cmd commands[2][4];
enum race_point { NO_RACE, BEFORE_ADD, AFTER_ADD };
static enum race_point race;

#define DECLARE_WORK(name, callback) struct work_struct name = { .fn = callback }
#define list_first_entry(head, type, member) \
	((type *)((char *)(head)->next - offsetof(type, member)))
#define dev_dbg(...) do { } while (0)
#define dev_info(...) do { } while (0)
#define dev_warn_ratelimited(...) do { } while (0)
#define device_pm_move_to_tail(...) do { } while (0)
#define trace_rpmh_tx_done(...) do { } while (0)
#define mm_boot_read_done(...) do { } while (0)
#define mm_boot_print_vote(...) do { } while (0)
#define mm_boot_print_timeout(...) do { } while (0)
#define kfree free
#define atomic_read(p) (*(p))
#define atomic_inc(p) (++*(p))
#define atomic_dec(p) (--*(p))
#define wake_up_all(p) wake_up(p)

static void deliver_late_irq(bool baseline, unsigned slot, bool good_ack);
static void bus_probe_device_deferred(struct device *dev);
static int __driver_probe_device(const struct device_driver *drv, struct device *dev);

static void list_init(struct list_head *entry) { entry->next = entry->prev = entry; }
static bool list_empty(const struct list_head *entry) { return entry->next == entry; }

static void list_add_tail(struct list_head *entry, struct list_head *head)
{
	entry->prev = head->prev;
	entry->next = head;
	head->prev->next = entry;
	head->prev = entry;
}

static void list_del_init(struct list_head *entry)
{
	entry->prev->next = entry->next;
	entry->next->prev = entry->prev;
	list_init(entry);
}

static void list_splice_tail_init(struct list_head *from, struct list_head *to)
{
	while (!list_empty(from)) {
		struct list_head *entry = from->next;

		list_del_init(entry);
		list_add_tail(entry, to);
	}
}

static void queue_work(const int *wq, struct work_struct *work)
{
	if (work->queued)
		return;
	assert(queue_len < ARRAY_SIZE(queue));
	work->queued = true;
	queue[queue_len++] = work;
}

static void run_one_work(void)
{
	assert(queue_len && !in_irq);
	struct work_struct *work = queue[0];

	memmove(queue, queue + 1, --queue_len * sizeof(*queue));
	work->queued = false;
	work->fn(work);
}

static void drain_work(void)
{
	unsigned remaining = 16;

	while (queue_len) {
		assert(remaining--);
		run_one_work();
	}
}

static void schedule_work(struct work_struct *work)
{
	assert(in_irq && !rsc.lock);
	assert(!(rsc.tcs_in_use[0] & BIT(irq_slot)) &&
	       !(rsc.tcs_stalled[0] & BIT(irq_slot)) && !io[0]);
	queue_from_irq++;
	queue_work(system_dfl_wq, work);
}

static void mutex_lock(int *mutex) { assert(!in_irq && !*mutex); *mutex = 1; }

static void mutex_unlock(int *mutex)
{
	assert(*mutex);
	*mutex = 0;
	if (race == AFTER_ADD && !list_empty(&deferred_probe_pending_list)) {
		race = NO_RACE;
		deliver_late_irq(false, 0, true);
		run_one_work();
	}
}

static void spin_lock(int *lock) { assert(!*lock); *lock = 1; }
static void spin_unlock(int *lock) { assert(*lock); *lock = 0; }
#define spin_lock_irq spin_lock
#define spin_unlock_irq spin_unlock

static bool test_bit(unsigned bit, const unsigned long *word) { return *word & BIT(bit); }
static void set_bit(unsigned bit, unsigned long *word) { *word |= BIT(bit); }
static void clear_bit(unsigned bit, unsigned long *word) { *word &= ~BIT(bit); }
static void wake_up(int *wq) { (*wq)++; }
static void get_device(struct device *device) { device->refs++; }
static void put_device(struct device *device) { assert(device->refs--); }
static bool dev_can_match(const struct device *device) { return !device->bound; }
static u32 readl_relaxed(const u32 *reg) { return *reg; }
static u32 readl(const u32 *reg) { return *reg; }

static void writel_relaxed(u32 value, u32 *reg)
{
	assert(reg == &io[RSC_DRV_IRQ_CLEAR]);
	io[RSC_DRV_IRQ_STATUS] &= ~value;
}

static u32 read_tcs_reg(const struct rsc_drv *drv, int reg, int slot)
{
	assert(reg == RSC_DRV_CMD_ENABLE && drv->lock);
	return enabled[slot];
}

static u32 read_tcs_cmd(const struct rsc_drv *drv, int reg, int slot, int cmd)
{
	assert(drv->lock);
	if (reg == RSC_DRV_CMD_MSGID)
		return msgids[slot][cmd];
	assert(reg == RSC_DRV_CMD_STATUS);
	return statuses[slot][cmd];
}

static void write_tcs_reg(const struct rsc_drv *drv, int reg, int slot, u32 value)
{
	assert(reg == RSC_DRV_CMD_ENABLE);
	enabled[slot] = value;
}

static void __tcs_set_trigger(struct rsc_drv *drv, int slot, bool trigger)
{
	assert(!trigger && !drv->lock);
	memset(statuses[slot], 0, sizeof(statuses[slot]));
}

static void enable_tcs_irq(struct rsc_drv *drv, int slot, bool on) { assert(false); }
static unsigned long mm_boot_save_done(struct rsc_drv *drv, const struct mm_boot_vote *done) { return 0; }

static const struct tcs_request *mm_boot_capture_timeout(struct rsc_drv *drv,
		struct rpmh_request *const *sent, int count, int stalled_slot, struct mm_boot_sample *sample)
{
	return NULL;
}

static void rpmh_tx_done(const struct tcs_request *req)
{
	assert(in_irq && !rsc.lock);
	rpmh_callbacks++;
}

#include "under-test.h"

static void deliver_late_irq(bool baseline, unsigned slot, bool good_ack)
{
	assert(!in_irq);
	if (good_ack)
		for (int cmd = 0; cmd < requests[slot].msg.num_cmds; cmd++)
			statuses[slot][cmd] = CMD_STATUS_ISSUED | CMD_STATUS_COMPL;
	io[RSC_DRV_IRQ_STATUS] = BIT(slot);
	irq_slot = slot;
	in_irq = true;
	if (baseline)
		baseline_tcs_tx_done(0, &rsc);
	else
		tcs_tx_done(0, &rsc);
	in_irq = false;
}

static int __driver_probe_device(const struct device_driver *drv, struct device *device)
{
	assert(!device->bound);
	device->attempts++;
	/* Model MDSS having to obtain a new actual vote, even after old TX-done. */
	if (!rsc.tcs_stalled[0]) {
		new_votes++;
		retry_vote_ms = now_ms;
		device->bound = true;
		return 0;
	}
	if (race == BEFORE_ADD) {
		race = NO_RACE;
		deliver_late_irq(false, 0, true);
		run_one_work();
	}
	return -EPROBE_DEFER;
}

static void bus_probe_device_deferred(struct device *device)
{
	assert(device->refs == 1);
	driver_probe_device(&driver, device);
}

static void reset(bool opt_in)
{
	assert(queue_len == 0);
	list_init(&deferred_probe_pending_list);
	list_init(&deferred_probe_active_list);
	list_init(&private.deferred_probe);
	private.device = &dev;
	dev = (struct device){ .p = &private };
	rsc = (struct rsc_drv){
		.tcs[ACTIVE_TCS] = { .mask = BIT(0) | BIT(1), .num_tcs = 2 },
		.salami_mm_addr = { mm_addr[0], mm_addr[1] },
		.dev = &dev, .regs = regs, .tcs_base = io,
	};
	deferred_trigger_count = queue_from_irq = new_votes = rpmh_callbacks = 0;
	first_deadline_ms = now_ms = 71648;
	driver_deferred_probe_enable = true;
	salami_mm_late_probe_retry = opt_in;
	race = NO_RACE;
}

static void start_transfer(unsigned slot, unsigned source, bool guard_mark)
{
	requests[slot].msg = (struct tcs_request){
		.num_cmds = ARRAY_SIZE(commands[slot]), .cmds = commands[slot],
		.wait_for_compl = true,
	};
	for (unsigned i = 0; i < ARRAY_SIZE(shared_addr); i++)
		commands[slot][i].addr = shared_addr[i];
	commands[slot][3].addr = mm_addr[source];
	for (int i = 0; i < requests[slot].msg.num_cmds; i++) {
		msgids[slot][i] = CMD_MSGID_RESP_REQ;
		statuses[slot][i] = CMD_STATUS_ISSUED | CMD_STATUS_COMPL;
	}
	enabled[slot] = BIT(requests[slot].msg.num_cmds) - 1;
	rsc.tcs[ACTIVE_TCS].req[slot] = &requests[slot].msg;
	set_bit(slot, rsc.tcs_in_use);
	if (!guard_mark)
		return;

	struct rpmh_request *sent[] = { &requests[slot] };

	statuses[slot][3] = CMD_STATUS_ISSUED;
	rpmh_rsc_batch_timeout(&rsc, sent, ARRAY_SIZE(sent));
	assert(test_bit(slot, rsc.tcs_stalled));
}

static void late_probe(bool baseline, bool opt_in, unsigned source, unsigned delay)
{
	reset(opt_in);
	start_transfer(0, source, true);
	assert(driver_probe_device(&driver, &dev) == -EPROBE_DEFER);
	assert(!list_empty(&deferred_probe_pending_list) && queue_len == 0);
	now_ms += delay;
	deliver_late_irq(baseline, 0, true);
	assert(!rsc.tcs_stalled[0] && rpmh_callbacks == 1);
	drain_work();
	if (baseline || !opt_in) {
		assert(!dev.bound && dev.attempts == 1 && new_votes == 0);
		assert(!list_empty(&deferred_probe_pending_list));
		/* A later independent driver binding supplies the missing event. */
		driver_deferred_probe_trigger();
		drain_work();
	} else {
		assert(queue_from_irq == 1 && retry_vote_ms == first_deadline_ms + delay);
	}
	assert(dev.bound && new_votes == 1 && dev.attempts == 2 && !dev.refs);
	printf("PASS MM%u +%u ms %s\n", source, delay, baseline ? "baseline pending until external trigger" :
	       opt_in ? "late completion re-runs probe and requests a new vote" : "opt-out preserves baseline");
}

static void test_enqueue_race(enum race_point point)
{
	reset(true);
	start_transfer(0, 0, true);
	race = point;
	assert(driver_probe_device(&driver, &dev) == -EPROBE_DEFER);
	assert(deferred_trigger_count == 2 && queue_from_irq == 1);
	drain_work();
	assert(dev.bound && dev.attempts == 2 && new_votes == 1 && !dev.refs);
	puts(point == BEFORE_ADD ? "PASS trigger before add is replayed by generation check" :
	     "PASS trigger across add boundary schedules one actual deferred reprobe");
}

static void test_incomplete_ack(void)
{
	for (unsigned fault = 0; fault < 5; fault++) {
		reset(true);
		start_transfer(0, 1, true);
		if (fault < 3) {
			/* MC0, SH1, MMCX response missing despite the MM1 response. */
			statuses[0][3] |= CMD_STATUS_COMPL;
			statuses[0][fault] &= ~CMD_STATUS_COMPL;
		} else if (fault == 3) {
			statuses[0][3] |= CMD_STATUS_COMPL;
			msgids[0][3] &= ~CMD_MSGID_RESP_REQ;
		} else {
			statuses[0][3] = CMD_STATUS_COMPL;
		}
		deliver_late_irq(false, 0, false);
		assert(!rsc.salami_mm_probe_retries && !queue_len && !queue_from_irq);
	}
	puts("PASS incomplete MC0/SH1/MMCX or malformed MM response never schedules a retry");
}

static void test_limits(void)
{
	reset(true);
	start_transfer(0, 0, false);
	deliver_late_irq(false, 0, true);
	assert(!queue_len && !rsc.salami_mm_probe_retries);
	start_transfer(0, 1, true);
	now_ms += 20000;
	assert(!queue_len && !queue_from_irq);
	deliver_late_irq(false, 0, true);
	deliver_late_irq(false, 0, false);
	assert(queue_from_irq == 1);
	start_transfer(0, 0, true);
	deliver_late_irq(false, 0, true);
	assert(queue_len == 1 && queue_from_irq == 2);
	drain_work();
	start_transfer(0, 1, true);
	deliver_late_irq(false, 0, true);
	assert(!queue_len && queue_from_irq == 2 && rsc.salami_mm_probe_retries == 2);
	puts("PASS ordinary success, no IRQ and duplicate IRQ do not kick; two events cap and coalesce");
}

static void test_shared_stall(void)
{
	reset(true);
	start_transfer(0, 0, true);
	start_transfer(1, 1, true);
	assert(driver_probe_device(&driver, &dev) == -EPROBE_DEFER);
	deliver_late_irq(false, 0, true);
	drain_work();
	assert(!dev.bound && dev.attempts == 2 && new_votes == 0);
	assert(!list_empty(&deferred_probe_pending_list) && !queue_len);
	deliver_late_irq(false, 1, true);
	drain_work();
	assert(dev.bound && dev.attempts == 3 && new_votes == 1 && queue_from_irq == 2);
	puts("PASS MM0 late ACK cannot bypass a still-stalled MM1 with shared votes");
}

static void test_irq_before_async_probe(void)
{
	reset(true);
	start_transfer(0, 0, true);
	deliver_late_irq(false, 0, true);
	drain_work();
	assert(!dev.bound && dev.attempts == 0 && deferred_trigger_count == 1);
	assert(driver_probe_device(&driver, &dev) == 0 && new_votes == 1);
	puts("PASS IRQ before async probe leaves a usable slot when the probe starts");
}

int main(void)
{
	for (unsigned source = 0; source < ARRAY_SIZE(mm_addr); source++) {
		late_probe(true, true, source, 2000);
		late_probe(true, true, source, 20000);
		late_probe(false, true, source, 2000);
		late_probe(false, true, source, 20000);
	}
	late_probe(false, false, 0, 2000);
	test_enqueue_race(BEFORE_ADD);
	test_enqueue_race(AFTER_ADD);
	test_irq_before_async_probe();
	test_incomplete_ack();
	test_limits();
	test_shared_stall();
}
