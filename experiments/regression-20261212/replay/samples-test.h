static void test_samples(void)
{
    for (unsigned i=0; i<sizeof(field_snapshots)/sizeof(*field_snapshots); ++i) {
        sample = &field_snapshots[i];
        u32 mm = sample->commands[3].resource;
        struct icc_path path = { .num_nodes = 1 };
        /* A/B unit control on the same code paths with the guard disabled.
         * jiffies advance in the mock wait function, never in real time. */
        reset_fixture(false, mm, STUCK_RESPONSE);
        assert(icc_set_bw(&path, 0, 1) == -ETIMEDOUT);
        assert(!icc_bw_lock && !path.reqs[0].peak_bw && icc_applies == 2);
        assert(icc_rollback_result == -ETIMEDOUT && jiffies == 20000);
        for (int j=0; j<5; ++j)
            assert(single_cmd(sample->commands[j].resource) == -ETIMEDOUT);
        assert(jiffies == 70000 && live == 1 && !controller.tcs_stalled[0]);
        late_irq();
        printf("CONTROL %.8s guard off: request and rollback 20000 simulated ms, after 5 conflicts 70000 ms\n", sample->boot);

        reset_fixture(true, mm, STUCK_RESPONSE);
        prepare_diagnostic();
        assert(icc_set_bw(&path, 0, 1) == -ETIMEDOUT);
        assert(!icc_bw_lock && !path.reqs[0].peak_bw && icc_applies == 2);
        assert(icc_rollback_result == -ETIMEDOUT && live == 1);
        assert(controller.tcs_stalled[0] == BIT(0) && reports == 1);
        char expected[64];
        snprintf(expected, sizeof(expected), "guarded_addr=%#x", mm);
        assert(strstr(diag_log, expected));
        for (int j=0; j<5; ++j)
            assert(single_cmd(sample->commands[j].resource) == -ETIMEDOUT);
        assert(jiffies == 10000 && submitted == 1 && live == 1);
        assert(single_cmd(GPU) == 0 && live == 1 && jiffies == 10000);
        /* Model a hypothetical delayed completion, not observed on the phone. */
        late_irq();
        assert(!controller.tcs_stalled[0] && !live);
        assert(icc_set_bw(&path, 0, 1) == 0 && path.reqs[0].peak_bw == 1);
        assert(jiffies == 10000 && !icc_bw_lock && !live);
        printf("PASS %.8s MM%u: request, rollback and 5 conflicts 10000 simulated ms, unrelated request, simulated late completion and retry\n",
               sample->boot, (unsigned)(mm == MM1));
        finish_diagnostic();
    }
    sample = NULL;
}
