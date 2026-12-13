// SPDX-License-Identifier: GPL-2.0
#include <assert.h>
#include <errno.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>

typedef uint32_t u32;
#define BIT(n) (1UL << (n))
#define ARRAY_SIZE(a) (sizeof(a) / sizeof((a)[0]))
#define container_of(ptr, type, member) ((type *)((char *)(ptr) - offsetof(type, member)))
#define time_before(a, b) ((long)((a) - (b)) < 0)
#define __counted_by(n)
#define MAX_RPMH_PAYLOAD 16
#define BCM_TCS_CMD_COMMIT_MASK BIT(30)
#define BCM_TCS_CMD_VALID_MASK BIT(29)
typedef uint64_t u64;
typedef uint32_t __le32;
typedef uint16_t u16, __le16;
typedef uint8_t u8;
enum { QCOM_ICC_BUCKET_AMC, QCOM_ICC_BUCKET_WAKE, QCOM_ICC_BUCKET_SLEEP, QCOM_ICC_NUM_BUCKETS };
#define QCOM_ICC_TAG_ALWAYS ((1U << QCOM_ICC_NUM_BUCKETS) - 1)
#define BCM_TCS_CMD_VOTE_MASK 0x3fffU
#define BCM_TCS_CMD(commit, valid, x, y) (((u32)(commit) << 30) | \
	((u32)(valid) << 29) | ((u32)(x) << 14) | (u32)(y))
#define do_div(n, base) ((n) /= (base))
#define max(a, b) ((a) > (b) ? (a) : (b))
struct list_head { struct list_head *prev, *next; };
static bool synced_state = true;
static void INIT_LIST_HEAD(struct list_head *head)
{
	head->prev = head;
	head->next = head;
}

static bool list_empty(const struct list_head *head)
{
	return head->next == head;
}

static bool list_is_last(const struct list_head *element, const struct list_head *head)
{
	return element->next == head;
}

static void list_add_before(struct list_head *node, struct list_head *next)
{
	node->prev = next->prev;
	node->next = next;
	next->prev->next = node;
	next->prev = node;
}

static void list_add_tail(struct list_head *node, struct list_head *head)
{
	list_add_before(node, head);
}

static void list_del_init(struct list_head *node)
{
	node->prev->next = node->next;
	node->next->prev = node->prev;
	INIT_LIST_HEAD(node);
}

#define list_entry(ptr, type, member) container_of(ptr, type, member)
#define list_next_entry(pos, member) list_entry((pos)->member.next, __typeof__(*(pos)), member)
#define list_for_each_entry(pos, head, member) \
	for (pos = list_entry((head)->next, __typeof__(*(pos)), member); \
	     &(pos)->member != (head); pos = list_next_entry(pos, member))
#define list_for_each_entry_safe(pos, tmp, head, member) \
	for (pos = list_entry((head)->next, __typeof__(*(pos)), member), tmp = list_next_entry(pos, member); \
	     &(pos)->member != (head); pos = (tmp), tmp = list_next_entry(tmp, member))

static void list_sort(void *priv, struct list_head *head,
		      int (*cmp)(void *, const struct list_head *, const struct list_head *))
{
	struct list_head sorted, *node, *before;

	INIT_LIST_HEAD(&sorted);
	while (!list_empty(head)) {
		node = head->next;
		list_del_init(node);
		for (before = sorted.next; before != &sorted; before = before->next)
			if (cmp(priv, node, before) < 0)
				break;
		list_add_before(node, before);
	}
	while (!list_empty(&sorted)) {
		node = sorted.next;
		list_del_init(node);
		list_add_tail(node, head);
	}
}

struct device { void *data; };
struct device_attribute { int unused; };
struct device_node { struct device_node *parent; };
struct work_struct { int unused; };
struct delayed_work { struct work_struct work; };
struct tcs_cmd { u32 addr, data; bool wait; };
enum rpmh_state { RPMH_ACTIVE_ONLY_STATE, RPMH_WAKE_ONLY_STATE, RPMH_SLEEP_STATE };
static unsigned long jiffies, work_delay;
static int system_wq;
static unsigned int scheduled, errors, warned, released;
static unsigned int invalidations, active_writes, low_power_writes;
static int active_result;
static bool blocked;
static struct tcs_cmd last_active[16], last_wake[16], last_sleep[16], late[16];
static unsigned int last_count, late_count;
static u32 mm0_wire, mm1_wire;
static bool oneplus, sm8550, rpmh_parent, apps_label, known_addr;
static u32 driver_id;

static bool of_machine_is_compatible(const char *name)
{
	return !strcmp(name, "oneplus,salami") ? oneplus :
		!strcmp(name, "qcom,sm8550") && sm8550;
}

static struct device_node *of_get_parent(struct device_node *node)
{
	return node->parent;
}

static void of_node_put(struct device_node *node) {}

static bool of_device_is_compatible(struct device_node *node, const char *name)
{
	return node && rpmh_parent && !strcmp(name, "qcom,rpmh-rsc");
}

static int of_property_match_string(struct device_node *node, const char *key,
				    const char *value)
{
	assert(node && !strcmp(key, "label") && !strcmp(value, "apps_rsc"));
	return apps_label ? 0 : -EINVAL;
}

static int of_property_read_u32(struct device_node *node, const char *key, u32 *ptr)
{
	assert(node && !strcmp(key, "qcom,drv-id"));
	*ptr = driver_id;
	return 0;
}

static u32 cmd_db_read_addr(const char *name)
{
	if (!strcmp(name, "MM0"))
		return 0x50030;
	assert(!strcmp(name, "MM1"));
	return known_addr ? 0x50034 : 0x50035;
}

static void mutex_lock(int *lock) { assert(!(*lock)++); }
static void mutex_unlock(int *lock) { assert((*lock)-- == 1); }
static struct delayed_work *to_delayed_work(struct work_struct *work)
{
	return container_of(work, struct delayed_work, work);
}

static void mod_delayed_work(int wq, struct delayed_work *work, unsigned long delay)
{
	scheduled++;
	work_delay = delay;
}

static void *dev_get_drvdata(struct device *dev) { return dev->data; }

static int kstrtobool(const char *buf, bool *value)
{
	if (!strcmp(buf, "1\n")) {
		*value = true;
		return 0;
	}
	if (!strcmp(buf, "0\n")) {
		*value = false;
		return 0;
	}
	return -EINVAL;
}

static bool rpmh_active_batch_stalled(struct device *dev,
				     const struct tcs_cmd *cmds, size_t count)
{
	if (!blocked)
		return false;
	for (size_t i = 0; i < count; i++)
		if (cmds[i].addr == 0x50030 || cmds[i].addr == 0x50034)
			return true;
	return false;
}

static void rpmh_invalidate(struct device *dev) { invalidations++; }

static void deliver(const struct tcs_cmd *cmd, unsigned int count)
{
	for (unsigned int i = 0; i < count; i++) {
		if (cmd[i].addr == 0x50030)
			mm0_wire = cmd[i].data;
		if (cmd[i].addr == 0x50034)
			mm1_wire = cmd[i].data;
	}
}

static int rpmh_write_batch(struct device *dev, enum rpmh_state state,
			    const struct tcs_cmd *cmd, u32 *count)
{
	unsigned int n = 0;

	for (unsigned int i = 0; count[i]; i++)
		n += count[i];
	assert(n <= ARRAY_SIZE(last_active));
	if (state == RPMH_WAKE_ONLY_STATE) {
		low_power_writes++;
		memcpy(last_wake, cmd, n * sizeof(*cmd));
		return 0;
	}
	if (state == RPMH_SLEEP_STATE) {
		low_power_writes++;
		memcpy(last_sleep, cmd, n * sizeof(*cmd));
		return 0;
	}
	assert(!blocked);
	active_writes++;
	last_count = n;
	memcpy(last_active, cmd, n * sizeof(*cmd));
	if (active_result) {
		late_count = n;
		memcpy(late, cmd, n * sizeof(*cmd));
		return active_result;
	}

	deliver(cmd, n);
	return 0;
}

#define pr_err(...) (++errors)
#define dev_warn(...) (++warned)
#define dev_info(...) (++released)
#include "under-test.h"

static struct bcm_voter voter;
static struct device dev;
static struct qcom_icc_node nodes[3];
static struct qcom_icc_bcm *bcms[3];

static void reset(bool armed)
{
	jiffies = 10;
	scheduled = errors = warned = released = 0;
	invalidations = active_writes = low_power_writes = 0;
	blocked = false;
	active_result = 0;
	late_count = mm0_wire = mm1_wire = 0;
	memset(last_active, 0, sizeof(last_active));
	memset(last_wake, 0, sizeof(last_wake));
	memset(last_sleep, 0, sizeof(last_sleep));
	memset(nodes, 0, sizeof(nodes));
	voter = (struct bcm_voter) {
		.dev = &dev, .tcs_wait = BIT(QCOM_ICC_BUCKET_AMC),
		.mm_floor_armed = armed, .mm_floor_deadline = 120000,
	};
	dev.data = &voter;
	INIT_LIST_HEAD(&voter.commit_list);
	INIT_LIST_HEAD(&voter.ws_list);
	for (size_t index = 0; index < ARRAY_SIZE(bcms); index++) {
		free(bcms[index]);
		bcms[index] = calloc(1, sizeof(*bcms[index]) + sizeof(bcms[index]->nodes[0]));
		struct qcom_icc_bcm *bcm = bcms[index];
		assert(bcm);
		bcm->addr = index < 2 ? salami_mm_addrs[index] : 0x50004;
		bcm->aux_data.vcd = index < 2 ? 4 : 0;
		bcm->aux_data.width = 64;
		bcm->aux_data.unit = 1670000;
		bcm->vote_scale = 1000;
		bcm->enable_mask = index == 1;
		bcm->num_nodes = 1;
		bcm->nodes[0] = &nodes[index];
		nodes[index].buswidth = 32;
		nodes[index].channels = 2;
		INIT_LIST_HEAD(&bcm->list);
		INIT_LIST_HEAD(&bcm->ws_list);
	}
}

static int submit(unsigned int mask)
{
	for (size_t i = 0; i < ARRAY_SIZE(bcms); i++)
		if (mask & BIT(i))
			qcom_icc_bcm_voter_add(&voter, bcms[i]);
	return qcom_icc_bcm_voter_commit(&voter);
}

static void release_floor(void)
{
	salami_mm_floor_release(&voter.mm_floor_work.work);
	assert(!voter.mm_floor_armed);
}

static void late_irq(void)
{
	assert(late_count);
	deliver(late, late_count);
	late_count = 0;
	active_result = 0;
	blocked = false;
}

static void check_target(void)
{
	struct device_node rsc = {}, bcm = { .parent = &rsc };

	reset(false);
	voter.np = &bcm;
	oneplus = sm8550 = rpmh_parent = apps_label = known_addr = true;
	driver_id = 2;
	assert(!salami_mm_floor_target(&voter));
	salami_mm_boot_floor = true;
	assert(salami_mm_floor_target(&voter));
	oneplus = false;
	assert(!salami_mm_floor_target(&voter));
	oneplus = true;
	sm8550 = false;
	assert(!salami_mm_floor_target(&voter));
	sm8550 = true;
	rpmh_parent = false;
	assert(!salami_mm_floor_target(&voter));
	rpmh_parent = true;
	apps_label = false;
	assert(!salami_mm_floor_target(&voter));
	apps_label = true;
	driver_id = 3;
	assert(!salami_mm_floor_target(&voter));
	driver_id = 2;
	known_addr = false;
	assert(!salami_mm_floor_target(&voter));
	known_addr = true;
	voter.tcs_wait = 0;
	assert(!salami_mm_floor_target(&voter));
	puts("PASS default-off and all Salami, APPS RSC, IRQ and Command DB target gates");
}

static void check_active_and_low_power(void)
{
	reset(false);
	assert(submit(3) == 0);
	assert(mm0_wire == 0 && mm1_wire == 0x40000000);
	assert(voter.mm_floor_sent == 0);

	reset(true);
	nodes[0].max_peak[QCOM_ICC_BUCKET_AMC] = 400000;
	nodes[1].sum_avg[QCOM_ICC_BUCKET_AMC] = 1;
	assert(submit(3) == 0);
	assert(mm0_wire == 0x200001df && mm1_wire == 0x60000001);
	assert(voter.mm_floor_sent == 0);
	assert(!last_active[0].wait && last_active[1].wait);

	nodes[0].max_peak[QCOM_ICC_BUCKET_AMC] = 0;
	nodes[1].sum_avg[QCOM_ICC_BUCKET_AMC] = 0;
	nodes[0].max_peak[QCOM_ICC_BUCKET_WAKE] = 400000;
	assert(submit(7) == 0);
	assert(last_active[0].addr == 0x50004 && last_active[0].data == 0x40000000);
	assert(mm0_wire == 0x20004001 && mm1_wire == 0x60000001);
	assert(voter.mm_floor_sent == 3 && voter.mm_floor_idle == 3);
	assert(low_power_writes == 2 && last_wake[0].data == 0x600001df);
	assert(last_sleep[0].data == 0x40000000);

	jiffies = voter.mm_floor_deadline;
	release_floor();
	assert(invalidations == 2 && low_power_writes == 2 && active_writes == 3);
	assert(released == 1 && warned == 0 && last_count == 2);
	assert(mm0_wire == 0 && mm1_wire == 0x40000000);
	assert(!last_active[0].wait && last_active[1].wait);
	puts("PASS opt-out, full 1670000 unit, zero-only floor, VCD-4 tail ACK, unrelated BCM and WAKE/SLEEP");
}

static void check_manual_release_and_real_vote(void)
{
	reset(true);
	assert(submit(3) == 0);
	nodes[0].max_peak[QCOM_ICC_BUCKET_AMC] = 400000;
	assert(submit(1) == 0);
	assert(mm0_wire == 0x600001df && voter.mm_floor_sent == 2);
	assert(salami_mm_floor_release_store(&dev, NULL, "0\n", 2) == -EINVAL);
	assert(!scheduled);
	assert(salami_mm_floor_release_store(&dev, NULL, "1\n", 2) == 2);
	assert(scheduled == 1 && work_delay == 0 && voter.mm_floor_deadline == jiffies);
	release_floor();
	assert(last_count == 1 && last_active[0].addr == 0x50034);
	assert(mm0_wire == 0x600001df && mm1_wire == 0x40000000);
	release_floor();
	assert(released == 1 && active_writes == 3);
	puts("PASS explicit first-frame release, one-shot, current real vote retained");
}

/* Replay the handoff seen in the phone logs. Keep the real display vote. */
static void check_automatic_handoff(void)
{
	reset(true);
	assert(submit(3) == 0);
	nodes[0].max_peak[QCOM_ICC_BUCKET_AMC] = 400000;
	assert(submit(1) == 0);
	jiffies = voter.mm_floor_deadline;
	release_floor();
	assert(released == 1 && !warned && last_count == 1);
	assert(last_active[0].addr == 0x50034 && last_active[0].wait);
	assert(mm0_wire == 0x600001df && mm1_wire == 0x40000000);
	nodes[0].max_peak[QCOM_ICC_BUCKET_AMC] = 0;
	assert(submit(1) == 0);
	assert(mm0_wire == 0x40000000);
	puts("PASS automatic handoff, idle MM1 released, later MM0 zero unchanged");
}

static void check_stalled_and_late(void)
{
	reset(true);
	active_result = -ETIMEDOUT;
	assert(submit(1) == -ETIMEDOUT);
	assert(voter.mm_floor_sent == 1 && late_count == 1 && errors == 1);
	late_irq();
	assert(mm0_wire == 0x60004001);
	release_floor();
	assert(mm0_wire == 0x40000000 && active_writes == 2 && !warned);

	reset(true);
	active_result = -ETIMEDOUT;
	assert(submit(1) == -ETIMEDOUT);
	blocked = true;
	release_floor();
	assert(warned == 1 && active_writes == 1);
	release_floor();
	assert(warned == 1 && active_writes == 1);
	late_irq();
	assert(mm0_wire == 0x60004001);
	assert(submit(1) == 0);
	assert(mm0_wire == 0x40000000);

	reset(true);
	assert(submit(1) == 0);
	jiffies = voter.mm_floor_deadline;
	assert(submit(1) == 0);
	assert(mm0_wire == 0x40000000 && !voter.mm_floor_sent);
	release_floor();
	assert(active_writes == 2);
	puts("PASS timeout preserved, late completion, blocked expiration, and deadline before delayed work");
}

int main(void)
{
	check_target();
	check_active_and_low_power();
	check_manual_release_and_real_vote();
	check_automatic_handoff();
	check_stalled_and_late();
	for (size_t i = 0; i < ARRAY_SIZE(bcms); i++)
		free(bcms[i]);
	return 0;
}
