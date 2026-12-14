#!/usr/bin/env python3
"""Integrated SM8550 MMSS replay against the three archived builds. Simulated ACK and DSI IRQ."""
from pathlib import Path
import runpy,tempfile,sys
here=Path(__file__).resolve().parent
prev=here.parents[2]/'build/phb110-mm-research-20261213'
lab=runpy.run_path('scripts/probes/test-phb110-lab.py')
old=runpy.run_path(str(prev/'replay.py'))
fn=lab['fn']
main=r"""
int main(void) {
    struct device client={.data="ae00000.display-subsystem"};
    struct device iris={.data="aa00000.video-codec"};
    salami_mm_start();
    init(true);
    display.reqs[0].dev=&client;
    video.reqs[0].dev=&iris;
    icc_sync_state(&dev);
    assert(mm0_wire==0x60004001 && mm1_wire==0x60000001);
    assert(!icc_set_bw(&video,15000000,0));
    assert(!icc_set_bw(&video,0,0));
    assert(!icc_set_bw(&display,0,400000));
    assert(mm0_wire==0x600001df && !salami_mm_handed_off());
    struct dpu_encoder_phys p;
    struct drm_encoder e={.e={.frame_busy_mask={1},.num_phys_encs=1,.phys_encs={&p},.crtc=1,.disp_info={1}}};
    dpu_encoder_frame_done_callback(&e,&p,1);
    assert(salami_mm_handed_off());
    assert(!icc_set_bw(&display,0,0));
#ifdef LAB_C
    assert(mm0_wire==0x40000000);
#else
    assert(mm0_wire==0x60004001);
#endif
    assert(mm1_wire==0x60000001 && !mm_owner);
    int sync0=0,sync1=0,display0=0,iris1=0;
    for (int i=0;i<mm_count;i++){
        struct salami_mm_event *r=&mm_events[i];
        if (!strcmp(r->what,"vote")) {
            if(!strcmp(r->origin,"sync") && !(r->a&BIT(29))) {
                sync0+=r->addr==0x50030;
                sync1+=r->addr==0x50034;
            }
            display0+=!strcmp(r->origin,"mdss") && r->addr==0x50030;
            iris1+=!strcmp(r->origin,"iris") && r->addr==0x50034;
        }
        if(strcmp(r->origin,"other") || !strcmp(r->what,"dsi-frame"))
            printf("%s %s addr=%x raw/a=%x sent/b=%x ret=%d\n",r->origin,r->what,r->addr,r->a,r->b,r->ret);
    }
    assert(sync0==1 && sync1==1 && display0==2 && iris1==2);
    puts("PASS MMSS synthetic client tags, zero pair, protected MM1 and post-frame MM0");
}
"""
for variant in 'ABC':
    w=Path(sys.argv[1])/('final-'+variant)
    image=w/'image-kernel-upper/drivers'
    core=(image/'interconnect/core.c').read_text()
    driver=(w.parent.parent/'boot-repro-20261213/base1/work/kernel/drivers/interconnect/qcom/icc-rpmh.c').read_text()
    assert 'ret = qcom_icc_bcm_voter_commit' in driver
    sync=(prev/'sync.c').read_text().split('int main(')[0].replace('struct icc_req *next;', 'struct icc_req *next; struct device *dev;')
    sync='#define REPAIRED 1\n#define dev_name(d) ((const char *)(d)->data)\n'+sync
    with tempfile.TemporaryDirectory() as tmp:
        td=Path(tmp)
        def compile_replay(td, name, contents, label):
            base=contents.split('static struct bcm_voter voter;')[0]
            lab['run'](td,name,base+sync+main,label)
        lab['test_voter'].__globals__['run']=compile_replay
        (td/'fabric.h').write_text(old['fabric']())
        (td/'icc.h').write_text('\n'.join([fn(driver,n) for n in ('qcom_icc_pre_aggregate','qcom_icc_aggregate','qcom_icc_set')]+[fn(core,n) for n in ('aggregate_requests','apply_constraints','icc_set_bw','icc_node_add','icc_sync_state')]))
        print('===',variant,flush=True)
        lab['test_voter'](td,old['k'],w,variant)
