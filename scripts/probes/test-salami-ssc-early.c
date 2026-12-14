// SPDX-License-Identifier: GPL-2.0-only
/* Run the SSC trial's actual built-in helpers with simulated SMEM under QEMU. */
#include <assert.h>
#include <errno.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

typedef uint32_t u32;
struct device { void *data; };
struct qcom_pas { struct device *dev; };
struct qcom_smp2p { unsigned remote_pid; struct smp2p_entry *outbound; };
struct smp2p_entry {
    struct qcom_smp2p *smp2p;
    const char *name;
    u32 *value;
    struct smp2p_entry *next;
};

static bool board, adsp;
static unsigned kicks, barriers, allocations;
static int alloc_result;
static unsigned char table[5236];
static size_t available = sizeof(table);

#define list_for_each_entry(pos, p, member) for (pos = *(p); pos; pos = pos->next)
#define of_machine_is_compatible(name) (board && !strcmp(name, "oneplus,salami"))
#define of_device_is_compatible(np, name) (adsp && !strcmp(name, "qcom,sm8550-adsp-pas"))
#define dev_get_drvdata(dev) ((dev)->data)
#define BIT(n) (1u << (n))
#define spin_lock_irqsave(lock, flags) ((flags) = 0)
#define spin_unlock_irqrestore(lock, flags) ((void)(flags))
#define readl(p) (*(p))
#define writel(v, p) (*(p) = (v))
#define trace_smp2p_update_bits(e, o, v)
#define qcom_smp2p_kick(e) (++kicks)
#define dev_warn(...)
#define dev_info(...)
#define QCOM_SMEM_HOST_ANY -1
#define IS_ERR(p) (!(p))
#define wmb() (++barriers)

static int qcom_smem_alloc(int host, int id, size_t size)
{
    assert(host == -1 && id == 130 && size == sizeof(table));
    allocations++;
    return alloc_result;
}

static void *qcom_smem_get(int host, int id, size_t *len)
{
    assert(host == -1 && id == 130);
    *len = available;
    return available ? table : NULL;
}

#include "ssc-helpers.inc"

int main(void)
{
    struct qcom_smp2p edge = { .remote_pid = 2 };
    struct device dev = { .data = &edge };
    struct qcom_pas pas = { .dev = &dev };
    u32 flag = 0x1009, master = 23;
    struct smp2p_entry sleep = { &edge, "sleepstate", &flag, NULL };
    struct smp2p_entry head = { &edge, "master-kernel", &master, &sleep };
    edge.outbound = &head;
    memset(table, 127, sizeof(table));

    adsp = true;
    smp2p_suspend(&dev);
    qcom_pas_salami_sensor_smem(&pas);
    assert(!kicks && !allocations && flag == 0x1009);
    board = true;
    adsp = false;
    edge.remote_pid = 1;
    smp2p_suspend(&dev);
    qcom_pas_salami_sensor_smem(&pas);
    assert(!kicks && !allocations && flag == 0x1009);

    adsp = true;
    edge.remote_pid = 2;
    smp2p_suspend(&dev);
    smp2p_suspend(&dev);
    assert(flag == 9 && kicks == 1);
    smp2p_resume(&dev);
    assert(flag == 0x1009 && kicks == 2 && master == 23);

    alloc_result = -ENOMEM;
    qcom_pas_salami_sensor_smem(&pas);
    alloc_result = 0;
    available = 0;
    qcom_pas_salami_sensor_smem(&pas);
    available = sizeof(table) - 1;
    qcom_pas_salami_sensor_smem(&pas);
    assert(table[0] == 127 && !barriers);
    available = sizeof(table);
    qcom_pas_salami_sensor_smem(&pas);
    for (size_t i = 0; i < sizeof(table); i++)
        assert(!table[i]);
    table[0] = 1;
    alloc_result = -EEXIST;
    qcom_pas_salami_sensor_smem(&pas);
    assert(table[0] == 1 && barriers == 1);
    puts("QEMU mock SMEM, sleepstate and device filter checks passed");
}
