// SPDX-License-Identifier: GPL-2.0-only
// DSP acknowledgements and mapping lifetime for the real calibration functions.
#include <stdio.h>
#include <stdbool.h>
#include <string.h>
#include <errno.h>
#include <assert.h>

#define Q6APM_VCAL_MAX_TABLES 2
#define APM_CMD_REGISTER_CFG 1
#define APM_CMD_DEREGISTER_CFG 2
#define guard(x) (void)
#define READ_ONCE(x) (x)
#define WRITE_ONCE(x,v) ((x)=(v))
#define dev_dbg(...)
#define dev_err(...)
struct device { int dummy; };
struct audioreach_graph_info { int dummy; };
struct q6apm_vcal_table {
    void *virt;
    bool allocated, registered, mapped, deregistered, send_called, response_seen;
    int map_rc, mem_map_handle;
};
struct q6apm_vcal {
    int lock, ntables;
    bool in_flight;
    struct q6apm_graph *graph;
    struct q6apm_vcal_table tbl[2];
};
struct q6apm { struct q6apm_vcal vcal; int voice_open_count, topology_uncertain, graph_lock, voice_lock; };
struct q6apm_graph { struct q6apm *apm; struct device *dev; };
static struct audioreach_graph_info graphs[2];
#define vcal_find_owner(...) (graphs+i)
#define vcal_qualify_absent(...) 0
#define vcal_load(g,t,fw,sid) ((t)->allocated=true,0)
#define vcal_qualify_blob(...) 1

enum fault { OK, REFUSED, ROLLBACK, TEARDOWN, MAP, REGISTER, UNMAP, STOP };
static enum fault failure;
static unsigned registrations, drops, frees, unmaps;

static int map(unsigned slot, int *handle)
{
    if (failure==MAP && slot==1) return -ETIMEDOUT;
    *handle=slot+1;
    return 0;
}
#define q6apm_map_cal_region(apm,i,addr,size,handle) map(i,handle)
static int q6apm_unmap_cal_region(struct q6apm *a, int i, int handle)
{
    assert(handle==i+1 && !a->vcal.tbl[i].registered);
    unmaps++;
    return failure==UNMAP ? -ETIMEDOUT : 0;
}
static void vcal_free(struct device *d, struct q6apm_vcal_table *t)
{
    assert(t->allocated && !t->mapped && !t->registered);
    t->allocated=false;
    ++frees;
}
static int vcal_send(struct q6apm_graph *g, struct q6apm_vcal_table *t, int cmd)
{
    assert(t->allocated && t->mapped);
    t->send_called=true;
    t->response_seen=true;
    if (cmd==APM_CMD_REGISTER_CFG) {
        ++registrations;
        if (registrations==2) {
            if (failure==REGISTER) {
                t->response_seen=false;
                return -ETIMEDOUT;
            }
            if (failure==ROLLBACK || failure==REFUSED) return -EINVAL;
        }
        return 0;
    }
    ++drops;
    return failure==ROLLBACK || failure==TEARDOWN ? -ETIMEDOUT : 0;
}
#include "cal.h"

int main(void)
{
    for (failure=OK; failure<=STOP; ++failure) {
        struct q6apm a={.voice_open_count=2};
        struct q6apm_graph g={.apm=&a}, other={.apm=&a};
        registrations=drops=frees=unmaps=0;
        int rc=q6apm_voice_cal_register(&g,0);
        if (failure==ROLLBACK || failure==REGISTER || failure==MAP) {
            assert(rc==-EUCLEAN && !a.vcal.ntables && !a.vcal.in_flight);
        } else if (failure==REFUSED) {
            assert(!rc && !a.vcal.ntables && drops==1 && frees==2 && unmaps==2);
        } else {
            assert(!rc && a.vcal.ntables==2);
            assert(q6apm_voice_cal_register(&other,0)==-EBUSY && registrations==2);
            q6apm_voice_cal_deregister(&other);
            assert(!drops && !unmaps && a.vcal.graph==&g);
        }
        if (failure==STOP) a.topology_uncertain=1;
        q6apm_voice_cal_deregister(&g);
        assert(!a.vcal.ntables && !a.vcal.graph && !a.vcal.in_flight);
        if (failure==OK || failure==REFUSED) {
            assert(frees==2 && unmaps==2 && !a.topology_uncertain);
            assert(!q6apm_voice_cal_register(&other,0) && a.vcal.ntables==2);
            q6apm_voice_cal_deregister(&other);
            assert(frees==4 && unmaps==4);
        } else {
            unsigned old=registrations;
            assert(a.topology_uncertain && a.vcal.tbl[0].allocated && a.vcal.tbl[0].mapped);
            assert(frees==(failure==ROLLBACK ? 1 : 0));
            assert(q6apm_voice_cal_register(&other,0)==-EUCLEAN && registrations==old);
            if (failure==ROLLBACK) assert(drops==1 && unmaps==1);
            if (failure==TEARDOWN || failure==UNMAP || failure==REGISTER)
                assert(a.vcal.tbl[1].allocated && a.vcal.tbl[1].mapped);
            if (failure==STOP || failure==REGISTER || failure==MAP) assert(!drops && !unmaps);
        }
    }
    puts("PASS register/refusal, rollback, teardown, map/register/unmap timeouts, STOP quarantine and retained buffers");
}
