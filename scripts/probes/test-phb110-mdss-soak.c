// SPDX-License-Identifier: GPL-2.0
/* Included after test-phb110-mdss-path.c. Keep the ICC state and history ring
 * across all transitions. Only the mock submission capture is per operation.
 */
static void peers(unsigned mask, bool reg_first, u32 rate)
{
    active_writes = 0;
    assert(!icc_set_bw(&cpu, 0, (mask & 1) ? rate : 0));
    if (reg_first)
        assert(!icc_set_bw(&other_regs, 0, (mask & 2) ? 57000 : 0));
    assert(!icc_set_bw(&other_data, 0, (mask & 4) ? 400000 : 0));
    if (!reg_first)
        assert(!icc_set_bw(&other_regs, 0, (mask & 2) ? 57000 : 0));
}

/* Verify the callback's two batches against the actual circular history.
 * The mock supplies a synchronous MM0 completion. CN1 is a batch result.
 */
static void check_suspend(unsigned start, unsigned mask)
{
#ifdef LAB_G
    const unsigned reg_batch = 0;
#else
    const unsigned reg_batch = 1;
#endif
    struct tcs_cmd cn = find(reg_batch, CN1);
    struct tcs_cmd mm = find(1 - reg_batch, MM0);
    assert(cn.wait && mm.wait);
    assert(cn.data == ((mask & 2) ? 0x6000006b : 0x40000000));
    assert(mm.data == ((mask & 4) ? 0x600001df : 0x40000000));
    assert(mm0_wire == mm.data);
    unsigned votes = 0, records = 0;
    for (unsigned i = start; i != mm_next; i = (i + 1) % MM_HISTORY) {
        struct salami_mm_event *e = &mm_events[i];
        assert(!e->ret);
        if (!strcmp(e->what, "vote") && e->addr == MM0) {
            assert(!strcmp(e->origin, "mdss") && e->a == mm.data && e->b == mm.data);
            votes++;
        }
        if (!strcmp(e->what, "cn1-result")) {
            assert(!votes && !strcmp(e->origin, "mdss") && e->addr == CN1);
            assert(e->a == cn.data && e->b == cn.wait);
            records++;
        }
    }
    assert(votes == 1 && records == 1 - reg_batch);
}

/* Final active commands for both paths after other consumers change demand.
 * If peers release both held paths, their order can differ from MDSS order.
 */
static void check_idle(unsigned mask, bool reg_first, bool both_held)
{
    assert(active_writes == 3);
    unsigned ri = reg_first ? 1 : 2, di = 3 - ri;
    struct tcs_cmd cn = find(ri, CN1), mm = find(di, MM0);
    assert(cn.data == ((mask & 2) ? 0x6000006b : 0x40000000));
    assert(mm.data == ((mask & 4) ? 0x600001df : 0x40000000));
    assert(mm0_wire == mm.data);
    if (both_held && !(mask & 6)) {
        assert(mm.wait && cn.wait && cn.data == 0x40000000 && mm.data == 0x40000000);
        assert((ri < di) == reg_first);
    }
}

/* PHB110 greeter samples, 2026-12-13: both clients use the same
 * mdp0-mem path. Reproduce the steady-state peaks and G's logged MM0
 * commands. The CPU request is synthetic. Only the first three states
 * are based on screen-on/off observations with the MDSS hold intact.
 */
static void greeter(void)
{
    peers(1, true, 9600000);
    for (int i = 0; i < other_data.num_nodes; i++)
        other_data.reqs[i].dev = &display;
    assert(data.reqs[0].peak_bw == 400000 && regs.reqs[0].peak_bw == 57000);
    for (unsigned i = 0; i < 2; i++) {
        active_writes = 0;
        assert(!icc_set_bw(&other_data, 0, 800000));
        assert(mm0_wire == 0x600003be);
        assert(!icc_set_bw(&other_data, 3919104, 800000));
        assert(mm0_wire == 0x624a83be);
        assert(qns_mem_noc_hf.node->avg_bw == 3919104);
        assert(qns_mem_noc_hf.node->peak_bw == 800000);
        assert(!icc_set_bw(&other_data, 0, 0));
        assert(mm0_wire == 0x600001df && active_writes == 3);
        assert(!qns_mem_noc_hf.node->avg_bw && qns_mem_noc_hf.node->peak_bw == 400000);
        assert(qhs_display_cfg.node->peak_bw == 57000);
        assert(!mm_frozen && !reports && !warnings);
        if (!i)
            continue;

        /* Hypothetical follow-up, without the matching hardware experiment. */
        active_writes = 0;
        unsigned start = mm_next;
        assert(!mdss_runtime_suspend(&display) && active_writes == 2);
        check_suspend(start, 1);
        assert(!qns_mem_noc_hf.node->peak_bw && !qhs_display_cfg.node->peak_bw);
        assert(!mdss_runtime_resume(&display) && active_writes == 4);
        assert(find(2, MM0).data == 0x600001df && find(3, CN1).data == 0x6000006b);
        assert(!mm_frozen && !reports && !warnings);
    }
    puts("PASS login MM0 600003be -> 624a83be -> 600001df; full zero only on mock suspend");
}

int main(void)
{
    const unsigned rounds = 512;
    unsigned peer_first = 0, peer_last = 0, zero = 0, reacquire = 0;
    unsigned transitions[8][8][2] = {0};
    u32 seed = 0x22811;
    setup();
    m.kms_ready = true;
    assert(!mdss_runtime_resume(&display));
    salami_mm_frame_done();
    assert(salami_mm_handed_off());
    /* Each group visits all 128 transitions. Rotate the starting mask,
     * vary CPU bandwidth and leave shared resources live between cycles.
     */
    for (unsigned pass = 0; pass < rounds; pass++) {
        for (unsigned k = 0; k < 128; k++) {
            unsigned key = (k * 53 + pass * 37) & 127;
            unsigned before = key & 7, after = (key >> 3) & 7;
            bool reg_first = key & 64;
            transitions[before][after][reg_first]++;
            seed = seed * 1664525u + 1013904223u;
            peers(before, !reg_first, 1 + (seed % 1000000));
            unsigned start = mm_next;
            active_writes = 0;
            assert(!mdss_runtime_suspend(&display) && active_writes == 2);
            check_suspend(start, before);
            assert(!data.reqs[0].peak_bw && !regs.reqs[0].peak_bw);
            assert(clock_off == clock_on);
            if (!(before & 4)) zero++;
            bool both = (before & 6) == 6;
            peers(after, reg_first, 1 + ((seed >> 3) % 1000000));
            check_idle(after, reg_first, both);
            if (both && !(after & 6)) {
                if (reg_first) peer_first++;
                else peer_last++;
            }
            if (!(before & 4) && (after & 4)) reacquire++;
            active_writes = 0;
            assert(!mdss_runtime_resume(&display) && active_writes == 2);
            assert(find(0, MM0).data == 0x600001df && find(0, MM0).wait);
            assert(find(1, CN1).data == 0x6000006b && find(1, CN1).wait);
            assert(clock_on == clock_off + 1 && read_attempts == clock_on);
            assert(!mm_frozen && !warnings && !reports && !v.mm_floor_armed);
            assert(salami_mm_handed_off());
        }
    }
    for (unsigned i = 0; i < 8; i++)
        for (unsigned j = 0; j < 8; j++)
            for (unsigned k = 0; k < 2; k++)
                assert(transitions[i][j][k] == rounds);
    assert(mm_count == MM_HISTORY && peer_first == 4*rounds && peer_last == 4*rounds);
    assert(zero == 64*rounds && reacquire == 32*rounds);
    printf("PASS %u cycles, MM0 zero at suspend %u, peer reacquires before resume %u\n",
           128*rounds, zero, reacquire);
    printf("PASS peers drop both after suspend: CN1 first %u, MM0 first %u\n",
           peer_first, peer_last);

    greeter();
    peers(0, true, 0);
    active_writes = 0;
    assert(!mdss_runtime_suspend(&display) && mm0_wire == 0x40000000);
    active_writes = 0;
    active_result = -ETIMEDOUT;
    unsigned clocks = clock_on, reads = read_attempts;
    assert(mdss_runtime_resume(&display) == -ETIMEDOUT && mm_frozen && reports == 1);
    assert(clock_on == clocks && read_attempts == reads && !data.reqs[0].peak_bw);
    unsigned last = mm_next;
    assert(mm_events[(last + MM_HISTORY - 1) % MM_HISTORY].ret == -ETIMEDOUT);
    assert(blocked && active_writes == 1 && find(0, MM0).data == 0x600001df);
    assert(late_count && mm0_wire == 0x40000000);
    inject(late, late_count);
    deliver(late, late_count);
    assert(mm0_wire == 0x600001df);
    assert(mm_frozen && mm_next == last && mm_count == MM_HISTORY);
    assert(clock_on == clocks && read_attempts == reads);
    puts("PASS timeout and late reply after ring wraps, clocks off, frozen tail preserved");
    return 0;
}
