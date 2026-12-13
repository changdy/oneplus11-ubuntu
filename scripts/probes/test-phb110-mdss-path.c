// SPDX-License-Identifier: GPL-2.0
/* Appended to the real MDSS, ICC and BCM functions by test-phb110-mdss-path.py. */
#define CN1 0x50020
#define MM0 0x50030
#define SH1 0x50008
#define VALID BIT(29)
static struct icc_node fabric_nodes[ARRAY_SIZE(fabric)];
static struct qcom_icc_provider qp[5];
static struct bcm_voter v;
static struct device peer;
static struct icc_path data, regs, cpu, other_regs, other_data;
static struct msm_mdss m = {
    .dev = &display, .mdss_data = &display, .num_mdp_paths = 1,
    .mdp_path = { &data }, .reg_bus_path = &regs, .reg_bus_bw = 57000,
};

static void connect_path(struct icc_path *p, struct qcom_icc_node **route,
                         int count, u32 tag, struct device *owner)
{
    assert(count <= ARRAY_SIZE(p->reqs));
    p->num_nodes = count;
    for (int i = 0; i < count; i++) {
        struct icc_req *r = &p->reqs[i];
        r->enabled = true;
        r->dev = owner;
        r->tag = tag;
        r->node = route[i]->node;
        r->next = r->node->req_list;
        r->node->req_list = r;
    }
}

static void setup(void)
{
    display.data = &m;
    oneplus = sm8550 = synced_state = true;
    v.dev = &display;
    v.tcs_wait = BIT(QCOM_ICC_BUCKET_AMC) | BIT(QCOM_ICC_BUCKET_WAKE);
    INIT_LIST_HEAD(&v.commit_list);
    INIT_LIST_HEAD(&v.ws_list);
    for (int i = 0; i < ARRAY_SIZE(qp); i++) {
        qp[i].p = (struct icc_provider) {
            .pre_aggregate = qcom_icc_pre_aggregate, .aggregate = qcom_icc_aggregate,
            .set = qcom_icc_set,
        };
        qp[i].voter = &v;
    }
    for (int i = 0; i < ARRAY_SIZE(resources); i++) {
        struct qcom_icc_bcm *b = resources[i];
        INIT_LIST_HEAD(&b->list);
        INIT_LIST_HEAD(&b->ws_list);
        for (int j = 0; j < b->num_nodes; j++) {
            struct qcom_icc_node *n = b->nodes[j];
            assert(n->num_bcms < ARRAY_SIZE(n->bcms));
            n->bcms[n->num_bcms++] = b;
        }
    }
    for (int i = 0; i < ARRAY_SIZE(fabric); i++) {
        struct qcom_icc_node *n = fabric[i];
        int group = (n == &ebi || n == &llcc_mc) ? 2 :
                    (n == &chm_apps || n == &qns_gem_noc_cnoc ||
                     n == &qnm_mnoc_hf || n == &qns_llcc) ? 1 :
                    (n == &qnm_gemnoc_cnoc || n == &qss_cfg) ? 3 :
                    (n == &qsm_cfg || n == &qhs_display_cfg) ? 4 : 0;
        n->node = &fabric_nodes[i];
        n->node->data = n;
        n->node->provider = &qp[group].p;
    }
    /* DT tags: mdp0-mem=always and cpu-cfg=active+WAKE. */
    connect_path(&data, data_route, ARRAY_SIZE(data_route), 7, &display);
    connect_path(&regs, regs_route, ARRAY_SIZE(regs_route), 3, &display);
    connect_path(&cpu, cpu_route, ARRAY_SIZE(cpu_route), 3, &peer);
    connect_path(&other_regs, regs_route, ARRAY_SIZE(regs_route), 3, &peer);
    connect_path(&other_data, data_route, ARRAY_SIZE(data_route), 7, &peer);
    salami_mm_start();
    jiffies = HZ * 192;
    assert(!v.mm_floor_armed);
}

static struct tcs_cmd find(unsigned batch, u32 addr)
{
    assert(batch < active_writes);
    for (unsigned i = 0; i < sent[batch].count; i++)
        if (sent[batch].cmd[i].addr == addr)
            return sent[batch].cmd[i];
    assert(0);
    return (struct tcs_cmd){0};
}

static void dump(unsigned n)
{
    for (unsigned i = 0; i < sent[n].count; i++) {
        struct tcs_cmd c = sent[n].cmd[i];
        printf(" %05x=%08x/%d", c.addr, c.data, c.wait);
    }
    puts("");
}

static void cycle(unsigned scenario, bool ready, bool show)
{
    /* Each flag adds a hypothetical consumer. Do not infer stock votes. */
    bool load = scenario & 1, reg_peer = scenario & 2, data_peer = scenario & 4;
    active_writes = 0;
    assert(!icc_set_bw(&cpu, 0, load ? 400000 : 0));
    assert(!icc_set_bw(&other_regs, 0, reg_peer ? 57000 : 0));
    assert(!icc_set_bw(&other_data, 0, data_peer ? 400000 : 0));
    m.kms_ready = ready;
    assert(!mdss_runtime_resume(&display));
    active_writes = mm_count = mm_next = 0;
    assert(!mdss_runtime_suspend(&display) && active_writes == 2);
    bool reg_first = false;
#ifdef LAB_G
    reg_first = ready;
#endif
    int rb = reg_first ? 0 : 1, db = 1 - rb;
    struct tcs_cmd cn = find(rb, CN1), mm = find(db, MM0);
    assert(mm.wait && mm.data == (data_peer ? 0x600001df : 0x40000000));
    assert(!!(cn.data & VALID) == reg_peer);
    assert(!data.reqs[0].peak_bw && !regs.reqs[0].peak_bw);
    unsigned cn_records = 0, votes = 0;
    int cn_index = -1, mm_index = -1;
    for (unsigned i = 0; i < mm_count; i++) {
        struct salami_mm_event *e = &mm_events[i];
        if (!strcmp(e->what, "vote") && e->addr == MM0) {
            assert(e->a == mm.data && e->b == mm.data && !strcmp(e->origin, "mdss"));
            mm_index = i;
            votes++;
        }
        if (strcmp(e->what, "cn1-result")) continue;
        assert(e->addr == CN1 && e->a == cn.data && e->b == cn.wait && !e->ret);
        assert(!strcmp(e->origin, "mdss"));
        cn_index = i;
        cn_records++;
    }
    assert(votes == 1);
#ifdef LAB_G
    assert(cn_records == 1 && (cn_index < mm_index) == reg_first);
#else
    assert(!cn_records);
#endif
    assert(!mdss_runtime_resume(&display) && active_writes == 4);
    assert(find(2, MM0).data == 0x600001df && find(2, MM0).wait);
    assert(find(3, CN1).data & VALID);
    assert(!!(find(0, SH1).data & VALID));
    assert(!!(find(1, SH1).data & VALID) == (load || reg_peer || data_peer));
    assert(!mm_frozen && !warnings && !reports);
    if (show) {
        printf("cpu=%d suspend #1:", load); dump(0);
        printf("cpu=%d suspend #2:", load); dump(1);
        printf("cpu=%d resume  #1:", load); dump(2);
        printf("cpu=%d resume  #2:", load); dump(3);
    }
    if (ready && !reg_peer && !data_peer) {
        assert(cn.data == 0x40000000 && cn.wait);
        assert(find(3, CN1).data == 0x6000006b);
        /* Compare the five addresses and RR flags to D's stalled request.
         * Other clients affect values on the shared memory route.
         */
        const u32 expected[] = {0x50000, SH1, 0x50004, MM0, 0x50068};
        assert(sent[2].count == ARRAY_SIZE(expected));
        for (int i = 0; i < ARRAY_SIZE(expected); i++) {
            assert(sent[2].cmd[i].addr == expected[i]);
            assert(sent[2].cmd[i].wait == (i != 1));
        }
    }
}

int main(void)
{
    setup();
    for (unsigned i = 0; i < 8; i++) {
        cycle(i, false, false);
        cycle(i, true, i <= 1);
    }
    puts("PASS 16 cycles: pre/post KMS, 8 peer combinations, no MM0 override");
    /* Inject failure at a new data request after a real zero in this model.
     * A synchronous mock returns the error, without simulating hardware time. */
    cycle(0, true, false);
    active_writes = 0;
    assert(!mdss_runtime_suspend(&display));
    assert(mm0_wire == 0x40000000);
    active_result = -ETIMEDOUT;
    clock_on = read_attempts = 0;
    assert(mdss_runtime_resume(&display) == -ETIMEDOUT);
    assert(!clock_on && !read_attempts && mm_frozen && reports == 1);
    assert(!data.reqs[0].peak_bw && !regs.reqs[0].peak_bw);
    puts("PASS forced wake timeout: error propagated, history frozen, no clocks or MMIO");
#ifdef LAB_G
    /* Independent CN1 preflight and write failures, with fresh mock traces.
     * Never unfreeze the real device or attempt a hardware retry.
     */
    for (int preflight = 0; preflight <= 1; preflight++) {
        mm_frozen = false;
        mm_next = mm_count = active_writes = 0;
        blocked_cn1 = preflight;
        active_result = preflight ? 0 : -ETIMEDOUT;
        assert(icc_set_bw(&regs, 0, 57000) == -ETIMEDOUT);
        assert(mm_frozen && mm_count && !regs.reqs[0].peak_bw);
        struct salami_mm_event e = mm_events[mm_count - 1];
        assert(!strcmp(e.what, preflight ? "cn1-block" : "cn1-result"));
        assert(e.addr == CN1 && e.a == 0x6000006b && e.b && e.ret == -ETIMEDOUT);
        assert(preflight ? active_writes == 0 : active_writes > 0);
    }
    puts("PASS CN1 preflight rejection vs transport timeout, no false success");
#endif
    return 0;
}
