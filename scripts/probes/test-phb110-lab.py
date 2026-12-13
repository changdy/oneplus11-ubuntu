#!/usr/bin/env python3
"""Cross-compile the actual callbacks from a rebuild-phb110-boot.sh --lab output.
QEMU user mode, mocked hardware and locks. All scratch files are disposable.
"""
from pathlib import Path
import re
import runpy
import subprocess as sp
import sys
import tempfile

HERE = Path(__file__).resolve().parent
GEN = runpy.run_path(str(HERE / "test-salami-mm-boot.py"))


def fn(src, name):
    return GEN["extract"](src, rf"^[^#/\s][^\n;]*\b{name}\([^;{{}}]*?\)\n\{{")


def run(td, name, contents, variant):
    exe = td / name
    sp.run(["aarch64-linux-gnu-gcc", "-O2", "-static", "-std=gnu11", "-Werror",
            "-Wno-pointer-sign", "-DLAB_" + variant, "-x", "c", "-", "-I", td,
            "-o", exe], input=contents, text=True, check=True)
    sp.run(["qemu-aarch64-static", exe], check=True)


def voter_fixture(td, kernel, obj, variant):
    image = obj / "image-kernel-upper/drivers"
    core = (image / "interconnect/core.c").read_text()
    rsc = (image / "soc/qcom/rpmh-rsc.c").read_text()
    voter = (image / "interconnect/qcom/bcm-voter.c").read_text()
    enc = (obj / "modules-kernel-upper/drivers/gpu/drm/msm/disp/dpu1/dpu_encoder.c").read_text()
    config = (kernel / "drivers/interconnect/qcom/icc-rpmh.h").read_text()
    assert ("!mm && salami_mm_handed_off()" in voter) == (variant == "C")
    assert ("mm0_test_used" in voter) == (variant == "E")
    assert ("mm0_runtime_min" in voter) == (variant == "F")
    assert ('"cn1-result"' in voter) == (variant in ("G", "H", "I", "J", "K", "L", "M", "N", "O", "P"))
    assert ("salami_mm0_restore" in voter) == (variant in ("H", "I", "J", "K", "L", "M", "N", "O", "P"))
    assert rsc.index("first = mm_boot_save_done(drv, done)") < rsc.index("rpmh_tx_done(req);")
    assert "salami_mm_frame_done();" in enc
    hz = re.search(r"^CONFIG_HZ=(\d+)$", (obj / f"lab-{variant}/kernel.config").read_text(), re.M)[1]
    extra = ("salami_mm0_data_batch", "salami_mm0_restore") if variant in ("H", "I", "J", "K", "L", "M", "N", "O", "P") else ()
    header = GEN["generate_header"](voter, config, extra)
    assert ("salami_mm0_cold_resume" in voter) == (variant in ("I", "K", "P"))
    assert ('"mm1-start"' in voter) == (variant in ("N", "O"))
    assert ('"mm0-stage"' in voter) == (variant == "O")
    assert ('"mm1-defer"' in voter) == (variant == "M")
    assert ('"mm0-peak"' in voter) == (variant in ("J", "K", "L"))
    if variant in ("I", "K", "P"):
        header = ("static bool salami_mm0_pending;\n" + fn(voter, "salami_mm0_cold_resume")
                  + "\n" + header)
    (td / "under-test.h").write_text(f"#define HZ {hz}\n" + header)
    fixture = (HERE / "test-salami-mm-boot.c").read_text()
    defs = core[core.index("#define MM_HISTORY"):core.index("static int salami_mm_history_show")]
    state = core[core.index("enum { MM_IDLE"):core.index("static void icc_summary_show_one")]
    ack = rsc[rsc.index("enum mm_boot_resource"):rsc.index("static bool mm_boot_enabled")]
    ack += "\nstruct rsc_drv {struct mm_boot_diag *mm_boot;};\n" + fn(rsc, "mm_boot_save_done")
    # Replay the original floor tests before enabling any lab-only frame signal.
    before = MOCK + defs + state + ack + IRQ + fn(enc, "dpu_encoder_frame_done_callback") + SAVE
    fixture = fixture.replace("static void deliver(", before + "\nstatic void deliver(")
    fixture = fixture.replace("deliver(cmd, n);", "inject(cmd,n); deliver(cmd,n);")
    fixture = fixture.replace("int main(void)", "static int regression(void)")
    return fixture


def test_voter(td, kernel, obj, variant):
    fixture = voter_fixture(td, kernel, obj, variant)
    run(td, "votes", fixture + EVENTS, variant)


MOCK = r"""
#define READ_ONCE(x) (x)
#define WRITE_ONCE(x,y) ((x)=(y))
#define DEFINE_RAW_SPINLOCK(x) int x
#define raw_spin_lock_irqsave(x,y) assert(!(*(x))++)
#define raw_spin_unlock_irqrestore(x,y) assert((*(x))--==1)
#define EXPORT_SYMBOL_GPL(x)
#define in_interrupt() 0
#define min(a,b) ((a)<(b)?(a):(b))
#define GENMASK(h,l) (((2UL<<(h))-1)&~((1UL<<(l))-1))
typedef int atomic_t;
#define ATOMIC_INIT(x) (x)
#define atomic_read(x) (*(x))
#define atomic_set(x,y) (*(x)=(y))
static int atomic_cmpxchg(int *p,int old,int n) { int v=*p; if(v==old)*p=n; return v; }
struct task_struct {int pid;};
static struct task_struct self={123};
#define current (&self)
static u64 ktime_get_ns(void) {static u64 now;return ++now;}
#define MAX_TCS_NR 1
#define CMD_STATUS_COMPL BIT(16)
#define CMD_STATUS_ISSUED BIT(8)
"""
IRQ = r"""
#define DPU_ENCODER_FRAME_EVENT_DONE 1
#define DPU_ENCODER_FRAME_EVENT_ERROR 2
#define DPU_ENCODER_FRAME_EVENT_PANEL_DEAD 4
#define INTF_DSI 1
#define trace_dpu_enc_frame_done_cb_not_busy(...) ((void)0)
#define trace_dpu_enc_frame_done_cb(...) ((void)0)
#define clear_bit(bit,mask) (*(mask)&=~BIT(bit))
#define timer_delete(...) ((void)0)
#define dpu_encoder_resource_control(...) ((void)0)
#define dpu_crtc_frame_event_cb(...) ((void)0)
struct dpu_encoder_phys {int id;};
struct dpu_encoder_virt {
    unsigned long frame_busy_mask[1];
    unsigned int num_phys_encs;
    struct dpu_encoder_phys *phys_encs[2];
    int frame_done_timeout_ms, crtc;
    struct {int intf_type;} disp_info;
};
struct drm_encoder {struct dpu_encoder_virt e;};
#define to_dpu_encoder_virt(arg) (&(arg)->e)
"""
SAVE = r"""
static bool missing;
static void inject(const struct tcs_cmd *cmd, unsigned int count) {
    struct mm_boot_diag diag={.addr={0x50030,0x50034,0x30080}};
    struct rsc_drv drv={&diag};
    struct mm_boot_vote done[MM_BOOT_COUNT]={0};
    for (int i=0;i<count;i++) for(int id=0;id<2;id++)
        if (cmd[i].addr==diag.addr[id])
            done[id]=(struct mm_boot_vote){1,2,cmd[i].data,missing?0x101:0x10101,cmd[i].wait};
    mm_boot_save_done(&drv,done);
}
"""
EVENTS = r"""
#if defined(LAB_D) || defined(LAB_E) || defined(LAB_F) || defined(LAB_G) || defined(LAB_H) || defined(LAB_I) || defined(LAB_J) || defined(LAB_K) || defined(LAB_L) || defined(LAB_N) || defined(LAB_O) || defined(LAB_M) || defined(LAB_P)
static void prepare_idle(bool early_release) {
    reset(true);
    salami_mm_start();
    mm_owner=current; mm_source="sync";
    assert(!submit(2) && mm1_wire==0x60000001);
    mm_source="mdss";
    nodes[0].max_peak[0]=400000;
    assert(!submit(1) && mm0_wire==0x600001df);
    salami_mm_frame_done();
    assert(salami_mm_handed_off());
    if (early_release)
        assert(salami_mm_floor_release_store(&dev,NULL,"1\n",2)==2);
    jiffies=voter.mm_floor_deadline;
    release_floor();
#ifdef LAB_M
    assert(voter.mm1_deferred == !early_release);
    assert(mm0_wire==0x600001df && mm1_wire==(early_release ? 0x40000000 : 0x60000001));
#else
    assert(mm0_wire==0x600001df && mm1_wire==0x40000000);
#endif
    nodes[0].max_peak[0]=0;
}

static void check_runtime_idle(void) {
#if defined(LAB_N) || defined(LAB_O)
    prepare_idle(false);
    assert(voter.mm1_unused);
    nodes[1].max_peak[0]=1;
    assert(!submit(2) && !voter.mm1_unused && mm1_wire==0x60000001);
    nodes[1].max_peak[0]=0;
    assert(!submit(2) && !voter.mm1_unused && mm1_wire==0x40000000);
    puts("PASS MM1 real owner disables pulse permanently");
#endif
    prepare_idle(true);
    assert(!submit(1) && mm0_wire==0x40000000);
    prepare_idle(false);
    jiffies+=70*HZ;
    assert(!submit(1));
    printf("first runtime idle MM0=%08x MM1=%08x\n",mm0_wire,mm1_wire);
#if defined(LAB_M)
    assert(mm0_wire==0x40000000 && mm1_wire==0x60000001);
    assert(scheduled==1 && work_delay==600*HZ && !voter.mm_floor_armed);
    unsigned int writes=active_writes;
    jiffies=voter.mm_floor_deadline+600*HZ;
    release_floor();
    assert(active_writes==writes+1 && !voter.mm1_deferred && mm1_wire==0x40000000);
    assert(last_count==1 && last_active[0].addr==0x50034 && last_active[0].wait);
    release_floor();
    assert(active_writes==writes+1 && !low_power_writes);

    prepare_idle(false);
    assert(salami_mm_floor_release_store(&dev,NULL,"1\n",2)==2);
    assert(!work_delay && scheduled==2);
    release_floor();
    assert(!voter.mm1_deferred && mm1_wire==0x40000000 && !voter.mm0_split);
    for (int failure=0; failure<2; ++failure) {
        prepare_idle(false);
        nodes[1].max_peak[0]=1;
        if (failure) active_result=-ETIMEDOUT;
        assert(submit(2)==(failure ? -ETIMEDOUT : 0));
        assert(!voter.mm1_deferred);
        if (failure) { inject(late,late_count); late_irq(); }
        writes=active_writes;
        release_floor();
        assert(active_writes==writes && mm1_wire==0x60000001);
    }
    prepare_idle(false);
    assert(!submit(2) && !voter.mm1_deferred && mm1_wire==0x40000000);
    writes=active_writes;
    release_floor();
    assert(active_writes==writes);
    puts("PASS deferred MM1 expiry, manual, zero, new owner and late response");
#elif defined(LAB_D) || defined(LAB_G) || defined(LAB_H) || defined(LAB_I) || defined(LAB_J) || defined(LAB_K) || defined(LAB_L) || defined(LAB_N) || defined(LAB_O) || defined(LAB_P)
    assert(mm0_wire==0x40000000 && !scheduled);
#elif defined(LAB_F)
    assert(voter.mm0_runtime_min && !voter.mm_floor_armed && !scheduled);
    assert(mm0_wire==0x60004001 && mm1_wire==0x40000000);
    assert(last_active[0].wait && !low_power_writes);
    const unsigned int seconds[]={2,11,3600,8*3600};
    for(unsigned int i=0;i<256;i++) {
        /* Move virtual jiffies only. This cannot model physical idle power. */
        jiffies+=seconds[i%ARRAY_SIZE(seconds)]*HZ;
        nodes[0].max_peak[0]=400000;
        assert(!submit(1) && mm0_wire==0x600001df && last_active[0].wait);
        nodes[0].max_peak[0]=0;
        assert(!submit(1) && mm0_wire==0x60004001 && last_active[0].wait);
        assert(!voter.mm_floor_armed && !scheduled && !low_power_writes && !mm_frozen);
    }
    assert(!submit(2) && mm1_wire==0x40000000);
    assert(!submit(3) && mm0_wire==0 && mm1_wire==0x40000000);
    assert(!last_active[0].wait && last_active[1].wait);
    nodes[0].max_peak[QCOM_ICC_BUCKET_WAKE]=400000;
    assert(!submit(1) && mm0_wire==0x60004001 && low_power_writes==2);
    assert(last_wake[0].data==0x600001df && last_sleep[0].data==0x40000000);
    unsigned int writes=active_writes;
    assert(salami_mm_floor_release_store(&dev,NULL,"1\n",2)==2);
    assert(!voter.mm0_runtime_min && active_writes==writes);
    assert(!submit(1) && mm0_wire==0x40000000);
    puts("PASS 256 simulated MM0 idle/wake pairs, no timer, opt-out, MM1, shared VCD and WAKE/SLEEP intact");
#else
    assert(mm0_wire==0x60004001 && mm1_wire==0x40000000);
    assert(last_active[0].wait && scheduled==1 && work_delay==10*HZ);
    unsigned long deadline=voter.mm_floor_deadline;
    jiffies+=HZ;
    assert(!submit(1) && mm0_wire==0x60004001 && scheduled==1 && deadline==voter.mm_floor_deadline);
    assert(!submit(2) && mm1_wire==0x40000000);
    jiffies+=HZ;
    nodes[0].max_peak[0]=400000;
    assert(!submit(1) && mm0_wire==0x600001df && !voter.mm_floor_armed);
    unsigned int before=active_writes;
    jiffies=deadline;
    release_floor();
    assert(before==active_writes && mm0_wire==0x600001df);
    nodes[0].max_peak[0]=0;
    assert(!submit(1) && mm0_wire==0x40000000 && scheduled==1);

    prepare_idle(false);
    assert(!submit(3) && mm0_wire==0 && mm1_wire==0x40000000 && !scheduled);
    assert(!submit(1) && mm0_wire==0x40000000 && !scheduled);
    prepare_idle(false);
    nodes[0].max_peak[QCOM_ICC_BUCKET_WAKE]=400000;
    assert(!submit(1) && mm0_wire==0x60004001 && low_power_writes==2);
    assert(last_wake[0].data==0x600001df && last_sleep[0].data==0x40000000);
    jiffies=voter.mm_floor_deadline;
    release_floor();
    assert(last_count==1 && last_active[0].addr==0x50030 && last_active[0].wait);
    assert(mm0_wire==0x40000000 && mm1_wire==0x40000000 && low_power_writes==2);
    prepare_idle(false);
    assert(!submit(1));
    jiffies=voter.mm_floor_deadline+1;
    assert(!submit(1) && mm0_wire==0x40000000);
    before=active_writes;
    release_floor();
    assert(before==active_writes);

    prepare_idle(false);
    assert(!submit(1));
    assert(salami_mm_floor_release_store(&dev,NULL,"1\n",2)==2);
    release_floor();
    assert(mm0_wire==0x40000000);
    puts("PASS MM0 once, no timer extension, actual vote survives, expiry and manual release, MM1 and WAKE/SLEEP intact");
#endif
    prepare_idle(false);
    assert(!submit(1));
    nodes[0].max_peak[0]=400000;
    active_result=-ETIMEDOUT;
    assert(submit(1)==-ETIMEDOUT && last_active[0].data==0x600001df && mm_frozen);
    unsigned int before_irq=active_writes;
    blocked=true;
    jiffies=voter.mm_floor_deadline;
    release_floor();
    assert(active_writes==before_irq);
    inject(late,late_count); late_irq();
    assert(mm0_wire==0x600001df);
    puts("PASS same injected wake timeout propagated; no destructive release after a newer request");
    mm_frozen=false; mm_count=mm_next=0;
}
#endif

int main(void) {
    assert(!regression());
    memset(bcms,0,sizeof(bcms));
    reset(true);
    salami_mm_start();
    mm_owner=current;
    mm_source="sync";
    assert(!submit(3));
    assert(mm0_wire==0x20004001 && mm1_wire==0x60000001);
    salami_mm_frame_done();
    assert(!salami_mm_handed_off());
    nodes[0].max_peak[0]=400000;
    assert(!submit(1));
    salami_mm_frame_done();
    assert(!salami_mm_handed_off());
    mm_source="mdss";
    missing=true; assert(!submit(1)); missing=false;
    salami_mm_frame_done();
    assert(!salami_mm_handed_off());
    assert(!submit(3)); /* tail is MM1, no explicit MM0 response */
    salami_mm_frame_done();
    assert(!salami_mm_handed_off());
    mm_rollback=true; assert(!submit(1)); mm_rollback=false;
    salami_mm_frame_done(); assert(!salami_mm_handed_off());
    salami_mm_vote_begin(0x6fffffff); salami_mm_ack(0x6fffffff,true);
    salami_mm_vote_end(0); salami_mm_frame_done(); assert(!salami_mm_handed_off());
    assert(!submit(1));
    nodes[0].max_peak[0]=0;
    assert(!submit(1)); salami_mm_frame_done();
    assert(!salami_mm_handed_off() && mm0_wire==0x60004001);
    nodes[0].max_peak[0]=400000;
    assert(!submit(1) && mm0_wire==0x600001df);
    assert(!salami_mm_handed_off());
    struct dpu_encoder_phys phys[2]={0};
    struct drm_encoder enc={.e={.num_phys_encs=2,.phys_encs={phys,phys+1},.crtc=1,.disp_info={INTF_DSI}}};
    dpu_encoder_frame_done_callback(&enc,phys,1); /* spurious, no busy frame */
    enc.e.frame_busy_mask[0]=1; dpu_encoder_frame_done_callback(&enc,phys,2);
    enc.e.frame_busy_mask[0]=1; enc.e.disp_info.intf_type=2; dpu_encoder_frame_done_callback(&enc,phys,1);
    assert(!salami_mm_handed_off());
    enc.e.disp_info.intf_type=INTF_DSI;
    enc.e.frame_busy_mask[0]=3; dpu_encoder_frame_done_callback(&enc,phys,1);
    assert(!salami_mm_handed_off());
    unsigned int writes=active_writes;
    dpu_encoder_frame_done_callback(&enc,phys+1,1);
    assert(salami_mm_handed_off() && active_writes==writes);
    nodes[0].max_peak[0]=0;
    assert(!submit(1) && mm1_wire==0x60000001);
#ifdef LAB_C
    assert(mm0_wire==0x40000000 && voter.mm_floor_sent==2);
#else
    assert(mm0_wire==0x60004001 && voter.mm_floor_sent==3);
#endif
    printf("PASS frame after real ACK: next idle MM0=%08x MM1=%08x, IRQ issued no writes\n",mm0_wire,mm1_wire);
    jiffies=voter.mm_floor_deadline;
    release_floor();
    assert(!(mm0_wire&BIT(29)) && !(mm1_wire&BIT(29)));
#if defined(LAB_D) || defined(LAB_E) || defined(LAB_F) || defined(LAB_G) || defined(LAB_H) || defined(LAB_I) || defined(LAB_J) || defined(LAB_K) || defined(LAB_L) || defined(LAB_N) || defined(LAB_O) || defined(LAB_M) || defined(LAB_P)
    check_runtime_idle();
#endif
    reset(true); salami_mm_start(); nodes[0].max_peak[0]=400000;
    active_result=-ETIMEDOUT;
    assert(submit(1)==-ETIMEDOUT && mm_frozen);
    unsigned int next=mm_next;
    inject(late,late_count); late_irq(); salami_mm_frame_done();
    assert(!salami_mm_handed_off() && mm_next==next);
    assert(mm_events[(mm_next+MM_HISTORY-1)%MM_HISTORY].ret==-ETIMEDOUT);
    for(int i=0;i<3;i++)free(bcms[i]);
    puts("PASS failed vote, late IRQ, frozen history, missing/composite ACK, sync, rollback, early zero and invalid frames");
}
"""


MDSS_MOCK = r"""
#include <assert.h>
#include <errno.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
typedef uint32_t u32;
#define __maybe_unused
#define DBG(...) ((void)0)
#define dev_err(...) ((void)0)
#define dev_err_ratelimited(...) (++reports)
#define dev_warn_ratelimited(...) (++warnings)
#define READ_ONCE(x) (x)
#define Bps_to_icc(x) ((x)/1000)
#define RPM_SUSPENDED 2
#define REG_MDSS_HW_VERSION 0
#define MDSS_HW_VER(m,n,p) ((m)<<28)
#define dev_get_drvdata(d) ((d)->data)
#define of_machine_is_compatible(x) (!strcmp(x,"oneplus,salami"))
#define of_device_is_compatible(np,x) (!strcmp(x,"qcom,sm8550-mdss"))
struct device { struct {int runtime_status,disable_depth;} power; void *data; };
struct msm_mdss {
    struct device *dev;
    bool kms_ready,is_mdp5;
    int num_mdp_paths,mdp_path[2],reg_bus_path,num_clocks,clocks,mmio;
    u32 reg_bus_bw;
    const void *mdss_data;
};
static int warnings,reports,clock_fail,fail_release;
static int fail_path, votes,withdrawals,clock_on,clock_off,read_attempts;
static int icc_set_bw(int p,u32 a,u32 b) {
    if (a || b) {
        assert(!a && b==(p==1 ? 400000 : 57000));
        votes++;
        return p==fail_path ? -ETIMEDOUT : 0;
    }
    withdrawals++;
    return p==fail_release ? -EIO : 0;
}
static int clk_bulk_prepare_enable(int count,int clocks){ clock_on++; return clock_fail ? -ENXIO : 0; }
static void clk_bulk_disable_unprepare(int count,int clocks){ clock_off++; }
static u32 readl_relaxed(int p){ read_attempts++; return 0; }
#define msm_mdss_6x_setup_ubwc(x) ((void)0)
#define msm_mdss_5x_setup_ubwc(x) ((void)0)
#define msm_mdss_4x_setup_ubwc(x) ((void)0)
"""

MDSS_TEST = r"""
int main(void) {
    struct device d={0};
    struct msm_mdss m={.dev=&d,.mdss_data=&d,.reg_bus_bw=57000,
        .num_mdp_paths=1,.mdp_path={1,0},.reg_bus_path=2};
    d.data=&m;
    for (int phase=0;phase<5;phase++) {
        m.kms_ready=phase!=0;
        d.power.runtime_status=phase==3?RPM_SUSPENDED:0;
        for (int fail=0;fail<3;fail++) {
            fail_path=fail;
            fail_release=phase==2 ? fail : 0;
            votes=withdrawals=clock_on=clock_off=read_attempts=warnings=reports=0;
            int ret=(phase==0||phase==4) ? mdss_runtime_resume(&d) :
                phase==2 ? mdss_pm_suspend(&d) : mdss_pm_resume(&d);
            bool checked=true;
#ifdef LAB_A
            checked=!phase;
#endif
            if (phase==2) {
                assert(!ret && clock_off==1 && withdrawals==2);
                assert(warnings==(checked && fail!=0));
            } else if (phase==3) {
                assert(!ret && !(votes+withdrawals+clock_on+clock_off+read_attempts));
            } else if (checked && fail) {
                assert(ret==-ETIMEDOUT && !clock_on && !read_attempts);
                assert(votes==fail && withdrawals==fail-1);
                assert(reports==(phase!=0));
            } else {
                assert(!ret && votes==2 && clock_on==1 && read_attempts==1);
            }
            if (phase==1 && fail==1)
                printf("system resume mdp timeout ret=%d clock=%d read=%d\n",ret,clock_on,read_attempts);
        }
    }
#ifndef LAB_A
    fail_path=2; fail_release=1; warnings=read_attempts=0;
    assert(mdss_runtime_resume(&d)==-ETIMEDOUT && warnings==1 && !read_attempts);
    fail_path=0; clock_fail=1; fail_release=2; withdrawals=warnings=0;
    assert(mdss_runtime_resume(&d)==-ENXIO && withdrawals==2 && warnings==1 && !read_attempts);
    clock_fail=fail_release=0;
    assert(!mdss_runtime_resume(&d) && read_attempts==1);
    puts("PASS secondary rollback failure, clock failure, clean retry at callback level");
#endif
    puts("PASS 15 MDSS callback cases (including timeout at both paths and suspended skip)");
}
"""


def test_mdss(td, kernel, obj, variant):
    path = obj / "modules-kernel-upper/drivers/gpu/drm/msm"
    src = (path / "msm_mdss.c").read_text()
    check = fn((path / "msm_drv.h").read_text(), "msm_mdss_is_salami")
    pm = fn((kernel / "include/linux/pm_runtime.h").read_text(), "pm_runtime_suspended")
    defines = "\n".join(re.findall(r"^#define MIN_IB_BW.*$", src, re.M))
    code = [MDSS_MOCK, defines, check, pm]
    for name in ("msm_mdss_enable", "msm_mdss_disable", "mdss_runtime_resume", "mdss_runtime_suspend",
                 "mdss_pm_resume", "mdss_pm_suspend"):
        code.append(fn(src, name))
    run(td, "display", "\n".join(code) + MDSS_TEST, variant)


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("Checks required")
    kernel, obj = map(Path, sys.argv[1:])
    variants = [v for v in "ABCDEFGHIJKLMNOP" if (obj / ("lab-" + v) / "boot.img").is_file()]
    variant, = variants
    sp.run(["sha256sum", "--strict", "--quiet", "-c", "SHA256SUMS"], cwd=obj, check=True)
    print("Testing", variant, "with hardware calls and locks stubbed", flush=True)
    with tempfile.TemporaryDirectory() as tmp:
        test_voter(Path(tmp), kernel, obj, variant)
        test_mdss(Path(tmp), kernel, obj, variant)
