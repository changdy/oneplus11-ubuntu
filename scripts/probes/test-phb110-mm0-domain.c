// SPDX-License-Identifier: GPL-2.0
/* Inject genpd provider results around the real driver callback. No voltage model. */
#define IS_BUILTIN(x) 1
#define RPM_RESUMING 2
struct generic_pm_domain { const char *name; };
struct generic_pm_domain_data { unsigned performance_state, rpm_pstate; };
static struct generic_pm_domain_data request;
static struct generic_pm_domain domain = {"mdss_gdsc"};
static int set_error, drop_error, domain_calls, callback_count, domain_errors;
static bool expect_vote, only_gate;
#define dev_gpd_data(d) (&request)
#undef dev_err
#define dev_err(...) (++domain_errors)

static int dev_pm_genpd_set_performance_state(struct device *dev, unsigned level)
{
    assert(dev == &display && expect_vote && !icc_bw_lock && !v.lock);
    domain_calls++;
    if (level) {
        assert(level == 256 && !request.performance_state && active_writes == 2);
        assert(!callback_count);
        if (set_error)
            return set_error;
    } else {
        assert(request.performance_state == 256 && callback_count == 1);
        if (drop_error)
            return drop_error;
    }
    request.performance_state = level;
    return 0;
}

static int __genpd_runtime_resume(struct device *dev)
{
    callback_count++;
    if (only_gate)
        return 37;
    assert(dev == &display);
    assert(request.performance_state == (expect_vote ? 256 : 0));
    return mdss_runtime_resume(dev);
}

/* GENPD */

static int domain_resume(bool split)
{
    assert(salami_mm0_cold_resume() == split);
    display.power.runtime_status = RPM_RESUMING;
    callback_count = domain_calls = 0;
    expect_vote = split;
    int ret = salami_mm0_domain_resume(&domain, &display);
    assert(domain_calls == 2 * split && callback_count == 1);
    assert(!request.performance_state && !domain_errors && !salami_mm0_cold_resume());
    return ret;
}

static bool domain_fault(const char *mode)
{
    display.power.runtime_status = RPM_RESUMING;
    if (!strcmp(mode, "domain")) {
        assert(salami_mm0_cold_resume());
        only_gate = true;
        assert(salami_mm0_domain_resume(&domain, &peer) == 37);
        domain.name = "mmcx";
        assert(salami_mm0_domain_resume(&domain, &display) == 37);
        domain.name = "mdss_gdsc";
        request.performance_state = 64;
        assert(salami_mm0_domain_resume(&domain, &display) == 37);
        request.performance_state = 0;
        request.rpm_pstate = 128;
        assert(salami_mm0_domain_resume(&domain, &display) == 37);
        request.rpm_pstate = 0;
        display.power.runtime_status = 0;
        assert(salami_mm0_domain_resume(&domain, &display) == 37);
        assert(!domain_calls && callback_count == 5);
        puts("PASS device, domain, existing requests and runtime transition filters");
        return true;
    }
    if (!strcmp(mode, "raise")) {
        expect_vote = true;
        set_error = -EIO;
        assert(salami_mm0_domain_resume(&domain, &display) == -EIO);
        assert(domain_calls == 1 && !callback_count && !request.performance_state);
        assert(active_writes == 2 && !clock_on && !read_attempts);
        puts("PASS failed raise blocks MDSS and all new ICC submissions");
        return true;
    }
    if (!strcmp(mode, "drop") || !strcmp(mode, "both")) {
        expect_vote = true;
        bool both = !strcmp(mode, "both");
        drop_error = -EIO;
        fail_at = both ? 4 : 0;
        int ret = salami_mm0_domain_resume(&domain, &display);
        assert(ret == (both ? -ETIMEDOUT : 0));
        assert(domain_calls == 2 && domain_errors == 1 && request.performance_state == 256);
        assert(!!clock_on == !both);
        puts("PASS failed drop diagnosed, original callback result retained");
        return true;
    }
    return false;
}
