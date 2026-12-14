/* SPDX-License-Identifier: GPL-2.0
 * Use the kernel functions assembled in replay.py, one SM8550 MMSS fabric.
 * No hardware model: record commands successfully delivered by mock RPMh.
 */
#include <limits.h>
#define max_t(t,a,b) max((t)(a),(t)(b))
#define WARN_ON(c) (c)
#define IS_ERR(p) 0
#define pr_debug(...) ((void)0)
#define dev_dbg(...) ((void)0)
#define trace_icc_set_bw(...) ((void)0)
#define trace_icc_set_bw_end(...) ((void)0)
#define hlist_for_each_entry(r,head,member) for (r=*(head);r;r=r->next)
struct icc_req {
    struct icc_node *node;
    struct icc_req *next;
    bool enabled;
    u32 avg_bw, peak_bw, tag;
};
struct icc_path { int num_nodes; struct icc_req reqs[2]; };
struct icc_node {
    struct icc_provider *provider;
    void *data;
    u32 avg_bw, peak_bw, init_avg, init_peak;
    struct list_head node_list;
    struct icc_req *req_list;
};
struct icc_provider {
    struct device *dev;
    struct list_head provider_list, nodes;
    void (*pre_aggregate)(struct icc_node *);
    int (*aggregate)(struct icc_node *,u32,u32,u32,u32 *,u32 *);
    void (*get_bw)(struct icc_node *,u32 *,u32 *);
    int (*set)(struct icc_node *,struct icc_node *);
    int inter_set;
};
struct qcom_icc_provider {struct icc_provider p; struct bcm_voter *voter;};
#define to_qcom_provider(ptr) container_of(ptr,struct qcom_icc_provider,p)
static int icc_lock, icc_bw_lock;
static struct list_head icc_providers;
static int providers_count=1;
#include "icc.h"
#include "fabric.h"

static struct icc_node nodes[13];
static struct bcm_voter voter;
static struct device dev;
static struct qcom_icc_provider qp;
static struct icc_path display, video;

static void link_path(struct icc_path *path, int start, int end) {
    path->num_nodes=2;
    for (int i=0; i<2; i++) {
        struct icc_req *req=&path->reqs[i];
        req->node=&nodes[i ? end : start];
        req->enabled=true;
        req->tag=QCOM_ICC_TAG_ALWAYS;
        req->node->req_list=req;
    }
}
static void init(bool floor) {
    oneplus=sm8550=true;
    synced_state=false;
    voter.dev=&dev;
    voter.tcs_wait=BIT(QCOM_ICC_BUCKET_AMC)|BIT(QCOM_ICC_BUCKET_WAKE);
#ifdef REPAIRED
    voter.mm_floor_armed=floor;
    voter.mm_floor_deadline=120*250;
    jiffies=1;
#else
    assert(!floor);
#endif
    INIT_LIST_HEAD(&voter.commit_list);
    INIT_LIST_HEAD(&voter.ws_list);
    qp.voter=&voter;
    qp.p=(struct icc_provider){.dev=&dev, .pre_aggregate=qcom_icc_pre_aggregate,
        .aggregate=qcom_icc_aggregate, .set=qcom_icc_set};
    INIT_LIST_HEAD(&qp.p.nodes);
    INIT_LIST_HEAD(&icc_providers);
    list_add_tail(&qp.p.provider_list,&icc_providers);
    for (int i=0;i<2;i++) {
        struct qcom_icc_bcm *b=resources[i];
        INIT_LIST_HEAD(&b->list);
        INIT_LIST_HEAD(&b->ws_list);
        for (int j=0;j<b->num_nodes;j++) {
            struct qcom_icc_node *qn=b->nodes[j];
            qn->bcms[qn->num_bcms++]=b;
        }
    }
    for (int i=0;i<13;i++) {
        nodes[i].data=fabric[i];
        fabric[i]->node=&nodes[i];
        icc_node_add(&nodes[i], &qp.p);
    }
    assert(mm0_wire==0x6fffffff && mm1_wire==0x60000001);
    link_path(&display,3,10);
    link_path(&video,5,11);
}
static void checkpoint(const char *tag) {
    printf("%-21s MM0=%08x MM1=%08x writes=%u ws=%u\n",
            tag,mm0_wire,mm1_wire,active_writes,low_power_writes);
}
int main(int argc, char **argv) {
    assert(argc==2);
    const int scenario=atoi(argv[1]);
    bool floor=(scenario>=1 && scenario<=4) || scenario==7;
    init(floor);
    checkpoint("initial");
    if (scenario==5) {
        assert(icc_set_bw(&display,0,400000)==0);
        assert(mm0_wire==0x6fffffff);
        checkpoint("early display demand");
    }
    if (scenario==6) {
        assert(icc_set_bw(&video,15000000,0)==0);
        checkpoint("early video demand");
    }
#ifdef REPAIRED
    if (scenario==3) {
        jiffies=voter.mm_floor_deadline;
        salami_mm_floor_release(&voter.mm_floor_work.work);
        checkpoint("timer before sync");
    }
#endif
    const unsigned int start=active_writes;
    if (scenario==7) active_result=-ETIMEDOUT;
    icc_sync_state(&dev);
    active_result=0;
    checkpoint("after sync");
    assert(active_writes-start==9);
    if (scenario==7) {
        assert(synced_state && !nodes[10].init_avg && !nodes[10].init_peak);
        assert(errors==1 && late_count==1 && late[0].addr==0x50030);
        assert(mm0_wire==0x6fffffff && mm1_wire==0x60000001);
        puts("MM0 timed out once in sync: still synced, HF init cleared, mock has last successful value.");
        return 0;
    }
    /* Only the last two MMSS members switched at the end of this sync. */
    assert(addr_seq[active_writes-2]==0x50030 && addr_seq[active_writes-1]==0x50034);
    assert(mm0_wire==(scenario==5 ? 0x600001df : floor && scenario!=3 ? 0x60004001 : 0x40000000));
    assert(mm1_wire==((floor && scenario!=3) || scenario==6 ? 0x60000001 : 0x40000000));
#ifdef REPAIRED
    if (scenario==2) {
        jiffies=voter.mm_floor_deadline;
        salami_mm_floor_release(&voter.mm_floor_work.work);
        checkpoint("timer before consumer");
        assert(mm0_wire==0 && mm1_wire==0x40000000);
        assert(!last_active[0].wait && last_active[1].wait);
    }
#endif
    if (scenario==4) {
        assert(icc_set_bw(&video,15000000,0)==0);
        assert(icc_set_bw(&video,0,0)==0);
        checkpoint("video used then idle");
        assert(mm1_wire==0x60000001);
    }
    assert(icc_set_bw(&display,0,400000)==0);
    assert(mm0_wire==0x600001df);
    checkpoint("display request");
#ifdef REPAIRED
    if (scenario==1 || scenario==4) {
        jiffies=voter.mm_floor_deadline;
        salami_mm_floor_release(&voter.mm_floor_work.work);
        checkpoint("timer after display");
        assert(mm0_wire==0x600001df && mm1_wire==0x40000000);
        assert(last_count==1 && last_active[0].addr==0x50034);
    }
#endif
    assert(icc_set_bw(&display,0,0)==0);
    assert(mm0_wire==0x40000000);
    checkpoint("display idle");
    assert(icc_set_bw(&display,0,400000)==0);
    assert(mm0_wire==0x600001df);
    checkpoint("off then resume");
    assert(!warned && !errors && !low_power_writes);
    return 0;
}
