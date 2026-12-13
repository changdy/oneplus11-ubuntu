#!/usr/bin/env python3
"""Replay MDSS -> DPU runtime PM and DRM commit sequencing on ARM64.

Uses Linux 7.3.5 resume/commit functions with synchronous mock PM callbacks,
no device links or concurrent work. No phone required.
"""
from pathlib import Path
import re
import runpy
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
lab = runpy.run_path(str(HERE / "test-phb110-lab.py"))
fn = lab["fn"]


def generate(kernel, pkg, label):
    msm = pkg / "modules-kernel-upper/drivers/gpu/drm/msm"
    mdss = (msm / "msm_mdss.c").read_text()
    kms = (msm / "msm_kms.c").read_text()
    dpu = (msm / "disp/dpu1/dpu_kms.c").read_text()
    pm = (kernel / "include/linux/pm_runtime.h").read_text()
    rpm = (kernel / "drivers/base/power/runtime.c").read_text()
    drm = (kernel / "drivers/gpu/drm/drm_atomic_helper.c").read_text()
    atomic = (kernel / "drivers/gpu/drm/msm/msm_atomic.c").read_text()
    assert ".atomic_commit_tail = msm_atomic_commit_tail," in kms
    assert ".atomic_commit = drm_atomic_helper_commit," in kms
    assert "funcs->atomic_commit_tail(state);" in fn(drm, "commit_tail")
    tail = fn(atomic, "msm_atomic_commit_tail")
    assert tail.index("->enable_commit(kms)") < tail.index("->wait_flush(kms, crtc_mask)")
    assert ("salami_atomic_commit" in kms) == (label in {"D", "E", "F", "G", "H", "I", "J", "K", "L", "M", "N", "O"})
    # Extend the existing MDSS fixture with a real PM parent/child relationship.
    mock = lab["MDSS_MOCK"].replace("int runtime_status,disable_depth;", """
        int runtime_status, disable_depth, runtime_error, last_status, request;
        int timer_autosuspends, deferred_resume, irq_safe, no_callbacks, ignore_children;
        int request_pending, usage_count, child_count, lock;
    """).replace("void *data;", "void *data; struct device *parent;")
    code = [mock, re.search(r"^#define MIN_IB_BW.*$", mdss, re.M)[0],
            fn((msm / "msm_drv.h").read_text(), "msm_mdss_is_salami"),
            fn(mdss, "msm_mdss_enable"), fn(mdss, "mdss_runtime_resume"), PM]
    code.append(lab["GEN"]["extract"](rpm, r"^static int rpm_resume\(struct device \*dev, int rpmflags\)\n"))
    code.append(fn(rpm, "__pm_runtime_resume"))
    for name in ("pm_runtime_get_sync", "pm_runtime_get_active", "pm_runtime_resume_and_get"):
        code.append(fn(pm, name))
    code += [DRM, fn(dpu, "dpu_kms_enable_commit"), fn(dpu, "dpu_kms_disable_commit"),
             TAIL, tail, fn(drm, "drm_atomic_helper_commit")]
    if label in {"D", "E", "F", "G", "H", "I", "J", "K", "L", "M", "N", "O"}:
        init = fn(kms, "msm_drm_kms_init")
        assert "if (msm_mdss_is_salami(dev->parent))" in init
        assert "funcs = &salami_config_funcs;" in init and "helper_private = &salami_helper_funcs;" in init
        assert ".atomic_commit = salami_atomic_commit," in kms
        assert ".atomic_commit_tail = salami_atomic_commit_tail," in kms
        for name in ("_dpu_danger_signal_status", "dpu_regset32_show", "dpu_kms_mdp_snapshot"):
            assert "dpu_diagnostic_get(" in fn(dpu, name)
        code += [fn(kms, "salami_atomic_commit"), fn(kms, "salami_atomic_commit_tail"),
                 fn(dpu, "dpu_diagnostic_get")]
    return "\n".join(code + [CASES])


PM = r"""
#define RPM_ACTIVE 0
#define RPM_RESUMING 1
#define RPM_SUSPENDING 3
#define RPM_GET_PUT 1
#define RPM_TRANSPARENT 2
#define RPM_ASYNC 4
#define RPM_NOWAIT 8
#define RPM_REQ_NONE 0
#define RPM_REQ_RESUME 1
#define __releases(x)
#define __acquires(x)
#define trace_rpm_resume(...)
#define trace_rpm_return_int(...)
#define might_sleep_if(...)
#define pm_runtime_deactivate_timer(...)
#define pm_runtime_cancel_pending(...)
#define pm_runtime_mark_last_busy(...)
#define dev_pm_disable_wake_irq_check(...)
#define dev_pm_enable_wake_irq_check(...)
#define wake_up_all(...)
#define rpm_idle(...)
#define queue_work(...) assert(0)
#define cpu_relax() assert(0)
#define DEFINE_WAIT(...)
#define prepare_to_wait(...) assert(0)
#define finish_wait(...)
#define schedule() assert(0)
#define spin_lock(p) assert((*(p))++ == 0)
#define spin_unlock(p) assert(--(*(p)) == 0)
#define spin_lock_irq(p) spin_lock(p)
#define spin_unlock_irq(p) spin_unlock(p)
#define spin_lock_nested(p,n) spin_lock(p)
#define spin_lock_irqsave(p,f) spin_lock(p)
#define spin_unlock_irqrestore(p,f) spin_unlock(p)
#define atomic_inc(p) (++*(p))
#define pm_runtime_get_noresume(d) (++(d)->power.usage_count)
#define pm_runtime_put_noidle(d) assert(--(d)->power.usage_count >= 0)
#define pm_runtime_put(d) pm_runtime_put_noidle(d)
#define pm_runtime_put_sync(d) pm_runtime_put_noidle(d)
#define __update_runtime_status(d,s) ((d)->power.runtime_status=(s))
static int child_error, child_resumes;
static int resume_child(struct device *dev) {
    assert(dev->parent->power.runtime_status == RPM_ACTIVE);
    child_resumes++;
    return child_error;
}
#define RPM_GET_CALLBACK(d,cb) ((d)->parent ? resume_child : mdss_runtime_resume)
static int rpm_callback(int (*cb)(struct device *), struct device *dev) {
    spin_unlock(&dev->power.lock);
    int ret=cb(dev);
    spin_lock(&dev->power.lock);
    return ret;
}
"""

DRM = r"""
#undef queue_work
struct platform_device { struct device dev; };
struct msm_kms;
struct drm_atomic_commit;
struct msm_pending_timer { int work; };
struct msm_kms_funcs {
    void (*enable_commit)(struct msm_kms *), (*disable_commit)(struct msm_kms *);
    void (*wait_flush)(struct msm_kms *,unsigned), (*flush_commit)(struct msm_kms *,unsigned);
    void (*complete_commit)(struct msm_kms *,unsigned);
    void (*prepare_commit)(struct msm_kms *,struct drm_atomic_commit *);
};
struct msm_kms {
    const struct msm_kms_funcs *funcs;
    struct msm_pending_timer pending_timers[1];
    unsigned pending_crtc_mask;
};
struct msm_drm_private { struct msm_kms *kms; };
struct dpu_kms { struct platform_device *pdev; };
struct drm_device { struct device *dev; struct msm_drm_private *dev_private; };
struct drm_atomic_commit {struct drm_device *dev; bool async_update;};
static struct platform_device child;
static struct device parent;
static struct dpu_kms dpu={&child};
static const struct msm_kms_funcs funcs;
static struct msm_kms kms={&funcs};
static struct msm_drm_private priv={&kms};
static struct drm_device drm={&child.dev,&priv};
#define to_dpu_kms(k) (&dpu)
static int fail_step, swaps, completed, queued, active_refs, unsafe, inline_updates;
static void commit_tail(struct drm_atomic_commit *s);
#define drm_atomic_helper_setup_commit(s,b) (fail_step==1 ? -EBUSY : 0)
#define INIT_WORK(...)
#define drm_atomic_helper_prepare_planes(d,s) (fail_step==2 ? -ENOMEM : 0)
#define drm_atomic_helper_wait_for_fences(...) (fail_step==3 ? -EINTR : 0)
#define drm_atomic_helper_swap_state(s,b) (fail_step==4 ? -EAGAIN : (++swaps, 0))
#define drm_atomic_helper_unprepare_planes(...)
#define drm_atomic_helper_async_commit(...) (++inline_updates)
#define drm_atomic_commit_get(...)
#define queue_work(...) (++queued)
"""

TAIL = r"""
static void check_planes(void) {
    active_refs = child.dev.power.usage_count;
    if (child.dev.power.runtime_status != RPM_ACTIVE) unsafe++;
}
static void flush(struct msm_kms *k, unsigned mask) { assert(k==&kms && mask==1); }
static const struct msm_kms_funcs funcs={
    .enable_commit=dpu_kms_enable_commit, .disable_commit=dpu_kms_disable_commit,
    .wait_flush=flush, .flush_commit=flush, .complete_commit=flush,
};
typedef long ktime_t;
#define get_crtc_mask(s) 1
#define can_do_async(...) false
#define trace_msm_atomic_commit_tail_start(...)
#define trace_msm_atomic_commit_tail_finish(...)
#define trace_msm_atomic_flush_commit(...)
#define trace_msm_atomic_wait_flush_start(...)
#define trace_msm_atomic_wait_flush_finish(...)
#define lock_crtcs(...)
#define unlock_crtcs(...)
#define atomic_set(...)
#define drm_atomic_helper_commit_modeset_disables(...)
#define drm_atomic_helper_commit_planes(...) check_planes()
#define drm_atomic_helper_commit_modeset_enables(...)
#define drm_crtc_index(...) 0
#define WARN_ON(...) assert(0)
#define drm_crtc_next_vblank_start(...) 1
#define ktime_sub(...) 0
#define msm_hrtimer_queue_work(...) assert(0)
#define drm_atomic_helper_commit_hw_done(...) (++completed)
#define drm_atomic_helper_cleanup_planes(...)
#define vblank_get(...)
#define vblank_put(...)
"""

CASES = r"""
#ifndef LAB_B
#define submit salami_atomic_commit
#define final_step salami_atomic_commit_tail
#else
#define submit drm_atomic_helper_commit
#define final_step msm_atomic_commit_tail
#endif
static void commit_tail(struct drm_atomic_commit *s) {
    final_step(s);
}

static struct msm_mdss mdss = { .dev=&parent, .mdss_data=&parent, .reg_bus_bw=57000,
    .num_mdp_paths=1, .mdp_path={1,0}, .reg_bus_path=2, .kms_ready=true };
static void reset(void) {
    parent=(struct device){.data=&mdss,.power.runtime_status=RPM_SUSPENDED};
    child.dev=(struct device){.parent=&parent,.power.runtime_status=RPM_SUSPENDED};
    fail_path=child_error=fail_step=child_resumes=0;
    votes=withdrawals=clock_on=clock_off=read_attempts=warnings=reports=0;
    swaps=queued=completed=active_refs=unsafe=inline_updates=0;
}
static void balanced(void) {
    assert(!parent.power.usage_count && !child.dev.power.usage_count);
    assert(!parent.power.lock && !child.dev.power.lock);
}
int main(void) {
    struct drm_atomic_commit s={.dev=&drm}, t={.dev=&drm};
    for (int path=1; path<=2; path++) {
        reset();
        fail_path=path;
        int rc=submit(&drm,&s,false);
        printf("path %d: ret=%d swap=%d unpowered_tail=%d refs=%d child_resumes=%d\n",
               path,rc,swaps,unsafe,child.dev.power.usage_count,child_resumes);
        assert(!clock_on && !read_attempts && !child_resumes);
        balanced();
#ifndef LAB_B
        assert(rc==-EBUSY && !swaps && !unsafe && !completed);
        assert(submit(&drm,&s,true)==-EBUSY && !queued && !swaps);
        assert(dpu_diagnostic_get(&child.dev)==-EBUSY);
        assert(parent.power.runtime_status==RPM_SUSPENDED && child.dev.power.runtime_status==RPM_SUSPENDED);
        assert(votes==3*path && withdrawals==3*(path-1));
        balanced();
        fail_path=0;
        assert(!submit(&drm,&s,false) && swaps==1 && completed==1 && !unsafe);
        assert(active_refs==2 && read_attempts==1 && child_resumes==1);
        balanced();
#else
        assert(!rc && swaps==1 && unsafe==1 && completed==1);
#endif
    }
#ifndef LAB_B
    puts("PASS both parent timeouts rejected before swap, diagnostics blocked, next healthy submit succeeded");
    puts("PASS no plane programming reached with suspended DPU in MSM atomic tail");
    reset();
    child_error=-EIO;
    assert(submit(&drm,&s,true)==-EIO && !swaps && !queued);
    balanced();
    child_error=0;
    assert(!submit(&drm,&s,false) && !unsafe && child_resumes==2);
    balanced();
    for (int i=1; i<=4; i++) {
        reset();
        fail_step=i;
        assert(submit(&drm,&s,false)<0 && !swaps && !completed);
        balanced();
    }
    reset();
    assert(!submit(&drm,&s,true) && !submit(&drm,&t,true) && swaps==2 && queued==2);
    assert(child.dev.power.usage_count==2 && !completed && child_resumes==1);
    commit_tail(&s);
    assert(child.dev.power.usage_count==1 && completed==1);
    commit_tail(&t);
    assert(!unsafe && completed==2);
    balanced();
    reset();
    s.async_update=true;
    assert(!submit(&drm,&s,true) && inline_updates==1 && !completed && !queued);
    balanced();
    fail_step=2;
    assert(submit(&drm,&s,true)==-ENOMEM && inline_updates==1);
    balanced();
    reset();
    fail_path=1;
    assert(submit(&drm,&s,true)==-EBUSY && !inline_updates);
    balanced();
    reset();
    assert(!dpu_diagnostic_get(&child.dev) && child.dev.power.usage_count==1);
    pm_runtime_put_sync(&child.dev);
    balanced();
    puts("PASS DPU error, DRM aborts, queued overlap, inline plane update and balanced usage counts");
#else
    puts("REPRODUCED unchecked DPU enable and plane programming callback after swap on both parent timeouts");
#endif
}
"""


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("Assertions required")
    kernel, control, *candidates = map(Path, sys.argv[1:])
    if not candidates:
        raise ValueError("Supply a B control and at least one D, E, F, G, H, I, J, K, L, M, N or O candidate")
    for pkg in [control, *candidates]:
        name, = [v for v in "BDEFGHIJKLMNO" if (pkg / f"lab-{v}/boot.img").is_file()]
        assert (name == "B") == (pkg == control)
        print("Testing", name, flush=True)
        subprocess.run(["sha256sum", "--quiet", "--strict", "-c", "SHA256SUMS"], cwd=pkg, check=True)
        assert (pkg / f"lab-{name}/boot.img").is_file()
        with tempfile.TemporaryDirectory() as tmp:
            lab["run"](Path(tmp), "commit", generate(kernel, pkg, name), name)
