// SPDX-License-Identifier: GPL-2.0-only
/* Mock requests, not hardware. The three callback bodies are loaded from
 * the locally verified .831 source files by test-phb110-stock-power.py.
 */
#include <assert.h>
#include <errno.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
typedef uint32_t u32;
typedef uint64_t u64;
/* DEFINITIONS */
#define SDE_ATRACE_BEGIN(...) ((void)0)
#define SDE_ATRACE_END(...) ((void)0)
#define SDE_EVT32_VERBOSE(...) ((void)0)
#define pr_debug(...) ((void)0)
#define pr_err(...) ((void)0)
#define Bps_to_icc(v) ((v) / 1000)
#define div_u64(x,y) ((x) / (y))
#define SDE_RSC_CLK_STATE 1
#define SDE_RSC_IDLE_STATE 0
#define SDE_RSC_INVALID_CRTC_ID (-1)
struct sde_power_data_bus_handle {
    unsigned data_paths_cnt;
    const char *data_bus_hdl[DATA_BUS_PATH_MAX];
    struct { u64 ab, ib; } curr_val;
};
struct dss_module_power { int vreg_config, num_vreg, clk_config, num_clk; };
struct sde_power_handle {
    struct dss_module_power mp;
    int phandle_lock, rsc_client;
    struct sde_power_data_bus_handle data_bus_handle[SDE_POWER_HANDLE_DBUS_ID_MAX];
    u64 ib_quota[SDE_POWER_HANDLE_DBUS_ID_MAX];
};
static char events[64];
static unsigned used;
static char fail;
static int record(char code)
{
    assert(used + 1 < sizeof events);
    events[used++] = code;
    events[used] = 0;
    return code == fail ? -ETIMEDOUT : 0;
}
static void mutex_lock(int *lock) { assert(!(*lock)++); }
static void mutex_unlock(int *lock) { assert(--*lock == 0); }
static int icc_set_bw(const char *name, u64 avg, u64 peak)
{
    assert(!avg);
    assert(*name == 'M' || *name == 'E');
    assert(!peak || peak == (*name == 'M' ? 2500000 : 800000));
    return record(peak ? *name : (*name == 'M' ? 'm' : 'e'));
}
static int msm_dss_enable_vreg(int a, int b, bool on) { return record(on ? 'V' : 'v'); }
static int msm_dss_enable_clk(int a, int b, bool on) { return record(on ? 'C' : 'c'); }
static int sde_power_scale_reg_bus(struct sde_power_handle *h, int index, bool locked)
{
    assert(locked && h->phandle_lock);
    return record(index == VOTE_INDEX_LOW ? 'B' : 'b');
}
static int sde_rsc_client_state_update(int client, int state, void *cfg, int crtc, void *wait)
{
    return record(state == SDE_RSC_CLK_STATE ? 'R' : 'r');
}
#define sde_power_mmrm_reserve(h) ((void)0)
#define sde_power_rsc_client_init(h) ((void)0)
#define sde_power_event_trigger_locked(h,evt) assert((h)->phandle_lock)
/* FUNCTIONS */

static void scenario(char fault, const char *expected)
{
    struct sde_power_handle h = {
        .rsc_client = 1,
        .data_bus_handle = {
            [SDE_POWER_HANDLE_DBUS_ID_MNOC] = {1, {"M"}},
            [SDE_POWER_HANDLE_DBUS_ID_EBI] = {1, {"E"}},
        },
        .ib_quota = {/* QUOTAS */},
    };
    used = 0;
    fail = fault;
    int rc = sde_power_resource_enable(&h, true);
    assert(!h.phandle_lock && rc == (fault ? -ETIMEDOUT : 0));
    if (!fault)
        assert(!sde_power_resource_enable(&h, false));
    printf("fault=%c calls=%s ret=%d MNOC-IB=%llu\n", fault ? fault : '-', events, rc,
           (unsigned long long)h.data_bus_handle[0].curr_val.ib);
    assert(!strcmp(events, expected));
    /* The optional middle path is absent. The stock error loop stops there.
     * A cached quota does not establish the state of any physical resource.
     */
    assert(h.data_bus_handle[0].curr_val.ib == (fault && fault != 'M' ? 2500000000ULL : 0));
}

int main(void)
{
    scenario(0, "MEVBRCrcbvem");
    scenario('M', "Mm");
    scenario('E', "MEe");
    scenario('V', "MEVe");
    scenario('B', "MEVBve");
    scenario('R', "MEVBRbve");
    scenario('C', "MEVBRCrbve");
    puts("PASS .831 SDE request ordering, ordinary release and six injected failures");
    return 0;
}
