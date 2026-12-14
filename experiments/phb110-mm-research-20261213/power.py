#!/usr/bin/env python3
"""Verify the current archived MDSS PM callbacks and the RPMhPD vote mapping.
Run inside SalamiBuild-Ubuntu with the repository as cwd. No device I/O.
"""
from pathlib import Path
import hashlib
import tempfile
import subprocess as sp
import re
import shutil
import struct

repo = Path.cwd()
build = Path('/opt/salami-build/boot-repro-20261213')
kernel = build / 'port1/kernel'
modpatch = build / 'rebuild1/modules.patch'
db = Path('build/rpmh-field-20261207/stock-rpmh-command-database.txt').read_text()
log = Path('build/regression-20261212/mm-pair-c-live/relay-collect.log').read_text(errors='replace')
mdss = Path('drivers/gpu/drm/msm/msm_mdss.c')
hdr = mdss.with_name('msm_drv.h')
rp = Path('drivers/pmdomain/qcom/rpmhpd.c')
pm = Path('include/linux/pm_runtime.h')


def fn(src, name):
    return re.search(r'^[^#/\s][^\n;]*\b'+name+r'\([^;{}]*?\)\n\{.*?^\}',src,re.M|re.S)[0]


def run(td, name, source):
    c = td/(name+'.c')
    c.write_text(source)
    sp.run(['aarch64-linux-gnu-gcc','-std=gnu11','-static','-Werror','-O2',c,'-o',td/name],check=True)
    print(sp.check_output(['qemu-aarch64-static',td/name],text=True),end='')


def module_test(td):
    for name in [mdss,hdr]:
        (td/name).parent.mkdir(parents=True,exist_ok=True)
        shutil.copyfile(kernel/name,td/name)
    sp.run(['git','apply','--include='+str(mdss),'--include='+str(hdr),modpatch],cwd=td,check=True)
    src = (td/mdss).read_text()
    assert '"qcom,sm8550-mdss", .data = &data_57k' in src
    assert re.search(r'data_57k = \{\s*.reg_bus_bw = 57000,',src)
    assert re.search(r'MIN_IB_BW\s+400000000UL',src)
    original = build/'rebuild1/modules-kernel-upper'
    for name in [mdss,hdr]:
        assert (original/name).read_bytes()==(td/name).read_bytes()
    assert 'SET_SYSTEM_SLEEP_PM_OPS(mdss_pm_suspend, mdss_pm_resume)' in src
    assert 'SET_RUNTIME_PM_OPS(mdss_runtime_suspend, mdss_runtime_resume, NULL)' in src
    assert 'msm_mdss_set_kms_ready(dev->parent, true)' in (original/mdss.with_name('msm_drv.c')).read_text()
    definitions='\n'.join(re.findall(r'^#define MIN_IB_BW.*$',src,re.M))
    code = '\n'.join([definitions,fn((td/hdr).read_text(),'msm_mdss_is_salami'),
                      fn((kernel/pm).read_text(),'pm_runtime_suspended')] +
                     [fn(src,n) for n in ['msm_mdss_enable','msm_mdss_disable',
                      'mdss_runtime_suspend','mdss_runtime_resume','mdss_pm_suspend','mdss_pm_resume']])
    run(td,'display',MDSS_MOCK + '\n'+ code + '\n'+MDSS_TEST)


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
static int fail_path, votes,withdrawals,clock_on,clock_off,read_attempts;
static int icc_set_bw(int p,u32 a,u32 b) {
    if (a||b) {
        assert(a==0 && b==(p==1 ? 400000 : 57000));
        votes++;
    } else withdrawals++;
    return p==fail_path ? -ETIMEDOUT : 0;
}
static int clk_bulk_prepare_enable(int count,int clocks){ clock_on++; return 0; }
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
    for(int phase=0;phase<5;phase++) {
        m.kms_ready=(phase!=0);
        d.power.runtime_status=(phase==3)?RPM_SUSPENDED:0;
        for(int fail=0;fail<=2;fail++) {
            fail_path=fail;
            votes=withdrawals=clock_on=clock_off=read_attempts=0;
            int ret=(phase==0 || phase==4) ? mdss_runtime_resume(&d) : phase==1 ?
                mdss_pm_resume(&d) : phase==2 ? mdss_pm_suspend(&d) : mdss_pm_resume(&d);
            printf("%s fail=%s ret=%d requests=%d withdraw=%d clk-on=%d clk-off=%d read-attempt=%d\n",
                (const char*[]){"probe","system-resume","system-suspend","already-runtime-suspended","runtime-resume-after-KMS"}[phase],
                (const char*[]){"none","mdp0-mem","cpu-cfg"}[fail],
                ret,votes,withdrawals,clock_on,clock_off,read_attempts);
            if(phase==0 && fail) {
                assert(ret==-ETIMEDOUT && clock_on==0 && read_attempts==0);
                assert(votes==fail && withdrawals==(fail==2));
            } else if(phase<=1 || phase==4) {
                assert(ret==0 && votes==2 && clock_on==1 && read_attempts==1);
            } else if(phase==2) {
                assert(ret==0 && withdrawals==2 && clock_off==1);
            } else assert(!ret && !(votes+withdrawals+clock_on+clock_off+read_attempts));
        }
    }
    puts("PASS 15 cases. Clock success and MMIO are mocks. No physical rail or panel was accessed.");
}
"""


def pd_test(td):
    src=(kernel/rp).read_text()
    bindings=(kernel/'include/dt-bindings/power/qcom,rpmhpd.h').read_text()
    dbrow=re.search(r'^0x30080: mmcx\.lvl \[(.*)\]',db,re.M)
    levels=struct.unpack('<16H',bytes.fromhex(dbrow[1]))
    defs='\n'.join(re.findall(r'^#define RPMH_REGULATOR_LEVEL_(?:TURBO|RETENTION)\s+\d+.*$',bindings,re.M))
    assert '#define RPMH_ARC_MAX_LEVELS\t32' in src
    pd=re.search(r'^struct rpmhpd \{.*?^\};',src,re.S|re.M)[0]
    votes=re.findall(r'MM boot (first-ack|prior-ack|prior-mmcx-submit) addr=0x30080 publish_ns=(\d+) irq_ns=(\d+) data=(0x\w+) rr=(\d) status=(0x\w+)',log)
    assert len(votes)==3 and votes[0][1:]==votes[1][1:]
    assert votes[1][3:]==('0x5','1','0x10101') and votes[2][3:]==('0x5','0','0x101')
    print('C log: last solicited ACK and last submission for MMCX:',votes[1:],flush=True)
    code='\n'.join([defs,'static u16 levels[]={'+','.join(map(str,levels))+'};',pd,PD_IO]+
                   [fn(src,n) for n in ['rpmhpd_update_level_mapping','rpmhpd_send_corner',
                                        'to_active_sleep','rpmhpd_aggregate_corner']])
    run(td,'corners',PD_DECL+'\n'+code+'\n'+PD_MAIN)


PD_DECL=r"""
#include <assert.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdint.h>
#include <errno.h>
#include <string.h>
typedef uint16_t u16;
typedef uint32_t u32;
struct generic_pm_domain {int placeholder;};
struct tcs_cmd {u32 addr,data;};
#define RPMH_ARC_MAX_LEVELS 32
#define IS_ERR(x) 0
#define PTR_ERR(x) -1
#define pr_debug(...) ((void)0)
#define max(a,b) ((a)>(b)?(a):(b))
enum {RPMH_ACTIVE_ONLY_STATE,RPMH_SLEEP_STATE,RPMH_WAKE_ONLY_STATE};
"""
PD_IO=r"""
static int idx, rr;
static u16 *cmd_db_read_aux_data(const char *name,size_t *len) {
    assert(!strcmp(name,"mmcx.lvl")); *len=sizeof(levels); return levels;
}
static int rpmh_write(struct device *d,int state,struct tcs_cmd *c,int n) {
    assert(state==RPMH_ACTIVE_ONLY_STATE); idx=c->data; rr=1; return 0;
}
static int rpmh_write_async(struct device *d,int state,struct tcs_cmd *c,int n) {
    if(state==RPMH_ACTIVE_ONLY_STATE) {idx=c->data; rr=0;} return 0;
}
"""
PD_MAIN=r"""
int main(void) {
    struct rpmhpd peer={.active_only=true};
    struct rpmhpd pd={.res_name="mmcx.lvl", .addr=0x30080, .peer=&peer};
    assert(!rpmhpd_update_level_mapping(&pd));
    printf("MMCX effective levels:");
    for(int i=0;i<pd.level_count;i++) printf(" %d->%u",i,pd.level[i]);
    assert(pd.level_count==6 && pd.level[5]==RPMH_REGULATOR_LEVEL_TURBO);
    puts(" (5=TURBO)");
    for(int i=0;i<6;i++) for (int j=0;j<6;j++) {
        pd.state_synced=true;
        pd.active_corner=i;
        assert(!rpmhpd_aggregate_corner(&pd,j));
        assert(idx==j && rr==(j>i));
    }
    puts("PASS all 36 synced corner transitions (peer disabled). Only increases require a response.");
    pd.active_corner=0;
    pd.state_synced=false;
    assert(!rpmhpd_aggregate_corner(&pd,0) && idx==5 && rr==1);
    assert(!rpmhpd_aggregate_corner(&pd,0) && idx==5 && rr==0);
    puts("PASS a 5->5 reissue uses rr=0 pre-sync, even when the requested corner is zero.");
    pd.state_synced=true;
    peer.enabled=true; peer.corner=5;
    assert(!rpmhpd_aggregate_corner(&pd,0) && idx==5 && rr==0);
    puts("PASS a peer holding corner 5 can produce the same rr=0. Origin is not identifiable from RR alone.");
}
"""


if __name__=='__main__':
    if not __debug__:
        raise RuntimeError('Checks required')
    assert hashlib.sha256(modpatch.read_bytes()).hexdigest()=='0defb6a5bda34c1ed4ae897461b8b2c3d2be2e4cff7c48c0a5e4a6289f50f3b9'
    assert sp.check_output(['git','-C',kernel,'rev-parse','HEAD^{tree}'],text=True).strip()=='96b2b129a6d82954c843d89fb82fee214516cb0b'
    assert not sp.check_output(['git','-C',kernel,'diff','HEAD','--',mdss,hdr,rp,pm,'include/dt-bindings/power/qcom,rpmhpd.h'])
    with tempfile.TemporaryDirectory() as tmp:
        module_test(Path(tmp))
        pd_test(Path(tmp))
