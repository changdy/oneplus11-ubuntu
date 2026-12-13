// SPDX-License-Identifier: GPL-2.0
/* Included after test-phb110-mdss-path.c setup by test-phb110-mm0-split.py. */
#ifdef LAB_O
#define LAB_N
#define PAIR 1
#else
#define PAIR 0
#endif
#ifdef LAB_N
#define LAB_H
#define PULSE 1
#else
#define PULSE 0
#endif
#define MM1 0x50034
#ifdef LAB_L
#define LAB_J
#define PEAK_DATA 0x60004bb2
#else
#define PEAK_DATA 0x60000bb2
#endif
#ifdef LAB_K
#define LAB_I
#define LAB_J
#endif
#if defined(LAB_I) || defined(LAB_J) || defined(LAB_M)
#define LAB_H
#endif
#ifdef LAB_J
#define PEAK 1
#else
#define PEAK 0
#endif
#ifdef LAB_H
#define SPLIT 1
#else
#define SPLIT 0
#endif

static void begin(void)
{
    setup();
    m.kms_ready = true;
    assert(!mdss_runtime_resume(&display));
    salami_mm_frame_done();
    assert(salami_mm_handed_off());
    v.mm_floor_armed = true;
    mm1_wire = 0x60000001; /* boot floor already on the simulated wire */
    v.mm_floor_sent = v.mm_floor_idle = BIT(1);
    salami_mm_floor_release(&v.mm_floor_work.work);
#ifdef LAB_M
    assert(!v.mm_floor_armed && v.mm1_deferred && mm1_wire == 0x60000001);
#else
    assert(!v.mm_floor_armed && mm1_wire == 0x40000000);
#endif
#ifdef LAB_H
    assert(v.mm0_split && !v.mm0_cold);
#endif
    active_writes = mm_count = mm_next = 0;
}

static void show(struct tcs_cmd c)
{
    printf("%05x=%08x/%d\n", c.addr, c.data, c.wait);
}

static void shapes(void)
{
#ifdef LAB_H
    int one[] = {5, 0}, two[] = {4, 1, 0};
    struct tcs_cmd buf[5];
    mm_owner = current;
    mm_source = "mdss";
    assert(salami_mm0_data_batch(captured, 5, one));
    assert(!salami_mm0_data_batch(captured, 5, two));
    assert(!salami_mm0_data_batch(captured, 4, one));
    for (int i = 0; i < 5; i++) {
        memcpy(buf, captured, sizeof(buf));
        buf[i].wait ^= 1;
        assert(!salami_mm0_data_batch(buf, 5, one));
        buf[i] = captured[i];
        buf[i].addr = 0x50034;
        assert(!salami_mm0_data_batch(buf, 5, one));
        buf[i] = captured[i];
        buf[i].data ^= BIT(30);
        assert(!salami_mm0_data_batch(buf, 5, one));
    }
    mm_source = "rollback";
    assert(!salami_mm0_data_batch(captured, 5, one));
    mm_source = "mdss";
    assert(!salami_mm0_restore(&v, captured) && active_writes == 2 + PEAK + 2 * PULSE);
    assert(sent[0].count == 4 && sent[1].count == 1 + PAIR);
    if (PAIR)
        assert(find(1, MM0).data == 0x200001df && !find(1, MM0).wait);
    if (PULSE)
        assert(find(1, MM1).data == 0x60000001 && find(3, MM1).data == 0x40000000);
    if (PEAK)
        assert(find(1, MM0).data == PEAK_DATA && find(1, MM0).wait);
    for (int i = 0; i < 5; i++) {
        struct tcs_cmd c = find(i == 3 ? 1 + PEAK + PULSE : 0, captured[i].addr);
        assert(c.data == captured[i].data && c.wait == captured[i].wait);
    }
    puts("PASS captured AMC request, malformed groups, waits, commit flags and rollback");
#endif
}

int main(int argc, char **argv)
{
    assert(argc == 2);
    const char *mode = argv[1];
    begin();
    if (!strcmp(mode, "shape")) {
        shapes();
        return 0;
    }
    bool manual = !strcmp(mode, "manual"), peer_active = !strcmp(mode, "peer");
    bool normal = !strcmp(mode, "normal"), stall = !strcmp(mode, "stall");
    bool settle = PEAK && !strcmp(mode, "settle");
    bool memory = !strcmp(mode, "memory"), conflict = !strcmp(mode, "blocked");
    bool withdraw = !strcmp(mode, "withdraw");
    bool up = PULSE && !strcmp(mode, "start"), down = PULSE && !strcmp(mode, "stop");
    bool occupied = PULSE && !strcmp(mode, "occupied");
    bool busy = PULSE && !strcmp(mode, "mm1-stalled");
#ifdef LAB_N
    assert(v.mm1_unused);
    if (occupied)
        v.mm1_unused = false;
#endif
    if (manual) {
        struct device dev = {.data=&v};
        assert(salami_mm_floor_release_store(&dev, NULL, "1\n", 2) == 2);
    }
    if (peer_active)
        assert(!icc_set_bw(&other_data, 0, 400000));
    for (int i = 0; i < (normal ? 128 : 1); i++) {
        if (normal)
            assert(!icc_set_bw(&cpu, 0, i % 2 ? 400000 : 0));
        active_writes = mm_count = mm_next = 0;
        if (withdraw)
            fail_at = 2;
        int ret = mdss_runtime_suspend(&display);
        if (withdraw) {
            assert(late_count && find(1, MM0).data == 0x40000000);
#ifdef LAB_H
            assert(!v.mm0_cold);
#endif
            printf("PASS failed withdrawal, callback=%d, no cold eligibility\n", ret);
            return 0;
        }
        assert(!ret && active_writes == 2);
        assert(find(0, CN1).data == 0x40000000);
        assert(find(1, MM0).data == (peer_active ? 0x600001df : 0x40000000));
        bool split = SPLIT && !manual && !peer_active;
#ifdef LAB_H
        assert(v.mm0_cold == split);
#endif
        bool pulse = PULSE && split && !occupied;
        if (conflict || busy) {
            late[0] = captured[3];
            if (busy)
                late[0].addr = MM1;
            late_count = 1;
        }
        if (memory || stall)
            fail_at = 3 + (stall && split) + (stall && pulse);
        if (up || down)
            fail_at = up ? 4 : 6;
        if (settle)
            fail_at = 5;
        clock_on = read_attempts = 0;
#ifdef LAB_I
        if (domain_fault(mode))
            return 0;
        ret = domain_resume(split);
#else
        ret = mdss_runtime_resume(&display);
#endif
#ifdef LAB_H
        assert(!v.mm0_cold);
#endif
        if (memory || stall || settle || conflict || up || down || busy) {
            assert(ret == -ETIMEDOUT && !clock_on && !read_attempts);
            assert(!data.reqs[0].peak_bw && !regs.reqs[0].peak_bw);
            if (conflict || busy) {
                assert(active_writes == 2);
                puts("PASS preflight blocked before any partial restore");
                return 0;
            }
            assert(active_writes == fail_at);
            bool solo = split && (stall || settle || up || down);
            bool group = PAIR && up;
            if (group) {
                assert(late_count == 2 && late[0].addr == MM0 && late[0].data == 0x200001df && !late[0].wait);
                assert(late[1].addr == MM1 && late[1].data == 0x60000001 && late[1].wait);
            }
            assert(late_count == (solo ? 1 + group : split ? 4 : 5));
            if (solo)
                assert(late[group].addr == ((up || down) ? MM1 : MM0));
            if (pulse && solo) {
                assert(late[group].wait && late[group].data == (up ? 0x60000001 : down ? 0x40000000 : 0x600001df));
                assert(mm1_wire == (up ? 0x40000000 : 0x60000001));
                assert(mm0_wire == (down ? 0x600001df : (PAIR && !up) ? 0x200001df : 0x40000000));
                assert(icc_set_bw(&other_data, 0, 400000) == -ETIMEDOUT && active_writes == fail_at);
            }
            if (solo && PEAK) {
                assert(late[0].data == (settle ? 0x600001df : PEAK_DATA));
                assert(mm0_wire == (settle ? PEAK_DATA : 0x40000000));
            }
            if (memory && split)
                for (int j = 0; j < late_count; j++)
                    assert(late[j].addr != MM0);
            int cpu_ret = icc_set_bw(&cpu, 0, 400000);
            assert(cpu_ret == (solo ? 0 : -ETIMEDOUT));
            assert(active_writes == fail_at + solo && late_count);
            printf("PASS MDSS=-110 clock=0 read=0 pending=%u cpu=%d\n", late_count, cpu_ret);
            return 0;
        }
        int offset = split ? 1 + PEAK + 2 * pulse : 0;
        int data_index = 2 + offset - pulse;
        if (pulse) {
            if (PAIR) {
                assert(sent[3].cmd[0].addr == MM0 && sent[3].cmd[1].addr == MM1);
                assert(find(3, MM0).data == 0x200001df && !find(3, MM0).wait);
            }
            assert(sent[3].count == 1 + PAIR && sent[4].count == 1 && sent[5].count == 1);
            assert(find(3, MM1).data == 0x60000001 && find(3, MM1).wait);
            assert(find(5, MM1).data == 0x40000000 && find(5, MM1).wait);
            assert(mm1_wire == 0x40000000);
        }
        assert(!ret && clock_on && active_writes == 4 + offset);
        assert(find(data_index, MM0).data == 0x600001df && find(data_index, MM0).wait);
        assert(find(3 + offset, CN1).data == 0x6000006b);
        if (PEAK && split) {
            assert(find(3, MM0).data == PEAK_DATA && sent[4].count == 1);
            assert(mm0_wire == 0x600001df);
        }
        assert(sent[2].count == (split ? 4 : 5));
        if (split)
            assert(sent[3].count == 1 + (pulse && PAIR) && sent[3].cmd[pulse && PAIR].wait);
        assert(!warnings && !reports && !mm_frozen);
        if (normal) {
            dump(0); dump(1);
            for (int j = 0; j < ARRAY_SIZE(captured); j++)
                show(find(j == 3 ? data_index : 2, captured[j].addr));
            dump(3 + offset);
            printf("lp=%u\n", low_power_writes);
        }
    }
    if (!normal)
        puts("PASS combined request retained");
    return 0;
}
