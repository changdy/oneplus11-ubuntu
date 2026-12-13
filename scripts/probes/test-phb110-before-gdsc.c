// SPDX-License-Identifier: GPL-2.0
/* Hardware, devres and locks are simulated. ICC/BCM, MDSS and the genpd
 * runtime-resume callback are extracted from the actual P build.
 */
#define RPM_RESUMING 2
#define IS_BUILTIN(x) 1
#define GENPD_STATE_OFF 1
#define GENPD_STATE_ON 0
#define str_has_prefix(s,p) (!strncmp(s,p,strlen(p)))
#define devm_icc_release 0
#define dev_dbg(...) ((void)0)
#define genpd_is_irq_safe(pd) 0
#define pm_runtime_enabled(d) 1
#define pm_runtime_is_irq_safe(d) 0
#define irq_safe_dev_in_sleep_domain(d,pd) 0
#define ktime_get() 0
#define ktime_to_ns(t) 0
#define dev_gpd_data(dev) (&request)
#define dev_to_genpd(dev) (&domain)
#define genpd_restore_performance_state(dev,s) ((void)0)
#define genpd_drop_performance_state(dev) 0
#define genpd_lock(pd) do { assert(!icc_bw_lock && !v.lock); mutex_lock(&domain_lock); } while (0)
#define genpd_unlock(pd) mutex_unlock(&domain_lock)
#define genpd_stop_dev(pd,dev) ((void)0)
typedef long long ktime_t;
typedef long long s64;
struct gpd_timing_data { long long resume_latency_ns; bool constraint_changed; };
struct generic_pm_domain_data { struct gpd_timing_data *td; unsigned rpm_pstate; };
struct generic_pm_domain {
    const char *name;
    int status;
    struct { bool max_off_time_changed; } *gd;
};
static struct generic_pm_domain_data request;
static struct generic_pm_domain domain = {"mdss_gdsc", GENPD_STATE_OFF};
static int release_errors, callbacks, powered, started;
static bool early_expected;
static const char *mode;
#define is(s) (!strcmp(mode,s))
#undef dev_err
#define dev_err(...) (++release_errors)

static void *devres_find(struct device *dev, int release,
                         int (*match)(struct device *,void *,void *),void *arg)
{
    static struct icc_path *path;
    assert(!domain_lock && !icc_bw_lock && !v.lock && dev == &display);
    path = &regs;
    assert(!match(dev,&path,arg));
    path = &data;
    return match(dev,&path,arg) ? &path : NULL;
}

/* EARLY */

/* A peer can finish powering the domain during the unlocked ICC call. */
static int before_with_race(struct device *dev, struct icc_path **held)
{
    int ret = salami_mm0_before_gdsc(dev,held);
    if (is("raced")) domain.status = GENPD_STATE_ON;
    return ret;
}
#define salami_mm0_before_gdsc before_with_race

static int genpd_power_on(struct generic_pm_domain *pd, int depth)
{
    assert(domain_lock && !icc_bw_lock && !clock_on && !read_attempts);
    powered++;
    if (early_expected) {
        assert(active_writes == 4 && sent[2].count == 4 && sent[3].count == 1);
        assert(find(3,MM0).data == 0x600001df && find(3,MM0).wait);
        assert(mm0_wire == 0x600001df && mm1_wire == 0x40000000);
    } else {
        assert(active_writes == 2);
    }
    if (is("power") || is("power-release"))
        return -EIO;
    pd->status = GENPD_STATE_ON;
    return 0;
}
static void genpd_power_off(struct generic_pm_domain *pd, int unused, int depth)
{
    assert(domain_lock && !icc_bw_lock);
    pd->status = GENPD_STATE_OFF;
}
static int genpd_start_dev(struct generic_pm_domain *pd, struct device *dev)
{
    assert(!domain_lock && pd->status == GENPD_STATE_ON && dev == &display);
    started++;
    return is("start") ? -ENODEV : 0;
}
static int __genpd_runtime_resume(struct device *dev)
{
    assert(!domain_lock && !clock_on && !read_attempts && powered && started);
    callbacks++;
    return mdss_runtime_resume(dev);
}

/* GENPD */

int main(int argc, char **argv)
{
    assert(argc == 2);
    mode = argv[1];
    begin();
    display.power.runtime_status = RPM_RESUMING;
    regs.name = "qnm_apps-qhs_display_cfg";
    data.name = "qnm_mdp@1780000.interconnect-ebi@interconnect-1";
    for (int i=0; i<(is("normal") ? 128 : 1); i++) {
        active_writes = mm_count = mm_next = 0;
        assert(!mdss_runtime_suspend(&display) && active_writes == 2);
        assert(mm0_wire == 0x40000000 && mm1_wire == 0x40000000 && salami_mm0_cold_resume());
        domain.status = GENPD_STATE_OFF;
        clock_on = read_attempts = powered = started = callbacks = 0;
        early_expected = !(is("manual") || is("other") || is("busy") || is("no-path") ||
                           is("already-on") || is("prepared"));
        if (is("other")) domain.name = "video_cc_mvs0_gdsc";
        if (is("no-path")) data.name = "unrelated-ebi";
        if (is("prepared")) display.power.is_prepared = 1;
        if (is("already-on")) domain.status = GENPD_STATE_ON;
        if (is("busy")) data.reqs[0].peak_bw = 1;
        if (is("manual")) {
            struct device mock = {.data=&v};
            assert(salami_mm_floor_release_store(&mock,NULL,"1\n",2)==2);
        }
        if (is("pre-memory")) fail_at = 3;
        if (is("pre-mm0")) fail_at = 4;
        if (is("recheck") || is("power-release")) fail_at = 5;
        if (is("reg")) fail_at = 6;
        if (is("clock")) clock_fail = 1;
        int ret = genpd_runtime_resume(&display);
        assert(!domain_lock && !icc_bw_lock && !v.lock);
        if (is("pre-memory") || is("pre-mm0")) {
            assert(ret == -ETIMEDOUT && !powered && !started && !callbacks);
            assert(!data.reqs[0].peak_bw && !regs.reqs[0].peak_bw && !clock_on && !read_attempts);
            if (is("pre-mm0")) {
                assert(late_count == 1 && late[0].addr == MM0);
                assert(!icc_set_bw(&cpu,0,400000));
            }
        } else if (is("power-release") || is("power") || is("start")) {
            assert(ret == (is("start") ? -ENODEV : -EIO) && !callbacks && !clock_on);
            assert(domain.status == GENPD_STATE_OFF && active_writes == 5);
            assert(find(4,MM0).data == 0x40000000);
            assert(release_errors == is("power-release"));
            assert(data.reqs[0].peak_bw == (is("power-release") ? 400000 : 0));
        } else if (is("recheck") || is("reg") || is("clock")) {
            assert(ret == (is("clock") ? -ENXIO : -ETIMEDOUT));
            assert(callbacks == 1 && !read_attempts && clock_on == is("clock"));
            assert(domain.status == GENPD_STATE_OFF && !regs.reqs[0].peak_bw);
            /* Both the full data batch and the CN1 batch include SH1.
             * A stalled shared command prevents a safe data rollback.
             */
            if (!is("clock")) {
                assert(late_count == (is("reg") ? 3 : 5));
                assert(late[is("reg") ? 0 : 1].addr == SH1);
                assert(active_writes == fail_at && release_errors == 1);
                assert(data.reqs[0].peak_bw == 400000 && warnings == is("reg"));
            } else {
                assert(!late_count && !release_errors && !data.reqs[0].peak_bw);
            }
        } else {
            assert(!ret && callbacks == 1 && clock_on == 1 && read_attempts == 1);
            assert(domain.status == GENPD_STATE_ON && !release_errors);
            if (early_expected) {
                assert(active_writes == 6 && find(4,MM0).data == 0x600001df);
                assert(find(5,CN1).data == 0x6000006b);
                int found = 0;
                for (unsigned j=0; j<mm_count; j++)
                    if (!strcmp(mm_events[j].what,"gdsc-on")) {
                        found++;
                        assert(mm_events[j].a == !is("raced") && mm_events[j].b == 1);
                    }
                assert(found == 1);
            }
        }
    }
    printf("PASS %s, simulated genpd/ICC/MDSS\n", mode);
}
