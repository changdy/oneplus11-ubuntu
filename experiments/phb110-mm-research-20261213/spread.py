#!/usr/bin/env python3
"""Offline address overlap test. Model one in-flight request, no device access.
Only the tested ICC paths are requesting bandwidth. CPU and DDR are separate probes.
"""
from replay import k, q, base, db, func, gen, sp, re, struct, tempfile, here, Path, compile_version, fixture
root=k.parents[1]
source=(k/q/'sm8550.c').read_text()
rsc=Path('drivers/soc/qcom/rpmh-rsc.c')
dbsrc=(k/rsc.with_name('cmd-db.c')).read_text()
log=Path('build/regression-20261212/mm-pair-c-live/relay-collect.log').read_text(errors='replace').split('# verified boot 03e30120-')[1].split('# verified boot ')[0]
trace=re.findall(r'MM boot requested cmd=\d+ addr=(0x\w+) data=(0x\w+) rr=(\d)',log)
assert len(trace)==5 and trace[3]==('0x50030','0x600001df','1')
dt=sp.check_output([root/'base1/work/kernel-build/scripts/dtc/dtc','-q','-I','dtb','-O','dts',base/'mm-pair-d-artifacts/salami.dtb'],text=True)
assert dt.count('interconnects = <0x07 0x02 0x03 0x07 0x0d 0x03 0x08 0x00 0x03 0x08 0x01 0x03')>=8
assert 'interconnects = <0xc3 0x03 0x07 0x08 0x01 0x07 ' in dt
assert '0xc3 0x05 0x07 0x08 0x01 0x07>' in dt
paths=['qnm_mdp qns_mem_noc_hf qnm_mnoc_hf qns_llcc llcc_mc ebi',
       'chm_apps qns_llcc','llcc_mc ebi','qnm_video qns_mem_noc_sf qnm_mnoc_sf qns_llcc llcc_mc ebi']
def network():
    members=set()
    bcms=[]
    types=['mm0','mm1','sh0','sh1','acv','mc0']
    for name in types:
        decl=gen['extract'](source,rf'^static struct qcom_icc_bcm bcm_{name} =')
        members.update(re.findall(r'&(\w+)',decl))
        m=re.search(rf'^(\w+): {name.upper()} \[(.*)\]',db,re.M)
        unit,width,vcd,_=struct.unpack('<IHBB',bytes.fromhex(m[2]))
        bcms.append(decl.replace('= {', f'= {{ .addr={m[1]}, .vote_scale=1000, .aux_data={{{unit},{width},{vcd},0}},',1)+';')
    nodes=[]
    for path in paths:
        members.update(path.split())
        for n,t in zip(path.split(),path.split()[1:]):
            assert '&'+t in gen['extract'](source,rf'^static struct qcom_icc_node {n} =')
    for n in sorted(members):
        node=gen['extract'](source, rf'^static struct qcom_icc_node {n} =')
        ch,w=(int(re.search(r'\.'+key+r' = (\d+)',node)[1]) for key in ['channels','buswidth'])
        nodes.append(f'static struct qcom_icc_node {n}={{.channels={ch},.buswidth={w}}};')
    nodes.append('static struct qcom_icc_node *fabric[]={&'+',&'.join(sorted(members))+'};')
    for i,path in enumerate(paths):
        nodes.append('static struct qcom_icc_node *route'+str(i)+'[]={&'+',&'.join(path.split())+'};')
    bcms.append('static struct qcom_icc_bcm *resources[]={&bcm_'+',&bcm_'.join(types)+'};')
    bcms.append('static struct tcs_cmd actual[]={'+','.join('{'+','.join(t)+'}' for t in trace)+'};')
    return '\n'.join(nodes+bcms)


stub=r"""
struct tcs_request {unsigned num_cmds; struct tcs_cmd *cmds;};
struct rsc_drv {int tcs_stalled;};
static struct tcs_request inflight_req;
static struct rsc_drv drv;
#define for_each_set_bit(s,v,n) for(s=0; s<(v); s++)
#define get_req_from_tcs(d,s) (&inflight_req)
#define SLAVE_ID(x) (((x)>>16)&15)
#define VRM_ADDR(x) (((x)>>4)&65535)
#define CMD_DB_HW_VRM 4
"""
guard=r"""
static unsigned int refused;
static bool rpmh_active_batch_stalled(struct device *dev, const struct tcs_cmd *cmds, size_t count) {
    bool r=batch_overlaps_stalled(&drv,cmds,count);
    if (r) refused++;
    return r;
}
"""
test=r"""
static struct icc_node nodes[64];
static struct bcm_voter v;
static struct qcom_icc_provider qp[3];
static struct device d;
static struct icc_path mdp,cpu,ddr,video;
static void path(struct icc_path *p,struct qcom_icc_node **route,int count,int tag){
    p->num_nodes=count;
    for(int j=0;j<count;j++){
        struct icc_req *r=&p->reqs[j];
        r->enabled=true;
        r->tag=tag;
        r->node=route[j]->node;
        r->next=r->node->req_list;
        r->node->req_list=r;
    }
}
static int probe(const char *label,struct icc_path *p,int expected){
    unsigned w=active_writes, r=refused;
    int err=icc_set_bw(p,0,400000);
    printf(" %s=%d",label,err);
    assert(err==expected);
    if(err) assert(active_writes==w && refused==r+2 && p->reqs[0].peak_bw==0);
    else assert(active_writes==w+1 && refused==r);
    return err;
}
int main(int argc,char **argv){
    int len=atoi(argv[1]);
    assert(len==6 || len==4 || len==2);
    oneplus=sm8550=true;
    v.dev=&d;
    v.tcs_wait=3;
    INIT_LIST_HEAD(&v.commit_list);
    INIT_LIST_HEAD(&v.ws_list);
    for(int i=0;i<3;i++){
        qp[i].p=(struct icc_provider){.dev=&d,.pre_aggregate=qcom_icc_pre_aggregate,
            .aggregate=qcom_icc_aggregate,.set=qcom_icc_set};
        qp[i].voter=&v;
    }
    for(int i=0;i<ARRAY_SIZE(resources);i++){
        struct qcom_icc_bcm *b=resources[i];
        INIT_LIST_HEAD(&b->list);
        INIT_LIST_HEAD(&b->ws_list);
        for(int j=0;j<b->num_nodes;j++){
            struct qcom_icc_node *n=b->nodes[j];
            n->bcms[n->num_bcms++]=b;
        }
    }
    assert(ARRAY_SIZE(fabric)<=64);
    for(int i=0;i<ARRAY_SIZE(fabric);i++){
        struct qcom_icc_node *n=fabric[i];
        n->node=&nodes[i]; nodes[i].data=n;
        int provider=(n==&ebi||n==&llcc_mc)?2:
            (n==&qns_llcc||n==&chm_apps||n==&qnm_mnoc_hf||n==&qnm_mnoc_sf)?1:0;
        nodes[i].provider=&qp[provider].p;
    }
    path(&mdp,route0,len,7); path(&cpu,route1,2,3); path(&ddr,route2,2,3); path(&video,route3,6,7);
    assert(icc_set_bw(&mdp,0,400000)==0);
    assert(last_count==(len==6?5:len==4?3:1));
    printf("display nodes=%d payload(addr:RR)",len);
    for(int i=0;i<last_count;i++){
        printf(" %x:%d",last_active[i].addr,last_active[i].wait);
        if(len==6) assert(last_active[i].addr==actual[i].addr && last_active[i].wait==actual[i].wait);
        if(last_active[i].addr==0x50030) assert(last_active[i].data==actual[3].data);
    }
    puts("");
    /* For the full route, replay the actual outstanding payload, including all other clients' votes.
     * Shorter routes are address-only counterfactuals. No hardware failure is simulated. */
    static struct tcs_cmd saved[16];
    memcpy(saved,len==6?actual:last_active,last_count*sizeof(*saved));
    inflight_req=(struct tcs_request){last_count,saved};
    drv.tcs_stalled=1;
    printf("with this payload marked stalled:");
    probe("CPU-LLCC",&cpu,len>=4?-ETIMEDOUT:0);
    probe("LLCC-DDR",&ddr,len==6?-ETIMEDOUT:0);
    probe("video-DDR",&video,len>=4?-ETIMEDOUT:0);
    printf(" (refused submissions incl. rollback=%u)\n",refused);
    drv.tcs_stalled=0;
    printf("after simulated slot retirement:");
    probe("CPU-LLCC",&cpu,0); probe("LLCC-DDR",&ddr,0); probe("video-DDR",&video,0);
    puts("");
}
"""
with tempfile.TemporaryDirectory() as tmp:
    src=compile_version(Path(tmp),'d').parent
    (src/rsc).parent.mkdir(parents=True)
    (src/rsc).write_bytes((k/rsc).read_bytes())
    sp.run(['git','apply','--include='+str(rsc),base/'mm-pair-d-artifacts/candidate-full-source.patch'],cwd=src,check=True)
    rscsrc=(src/rsc).read_text()
    macros=stub+func(dbsrc,'cmd_db_match_resource_addr')+'\n'+func(rscsrc,'batch_overlaps_stalled')+'\n'+guard
    mock=fixture.replace(func(fixture,'rpmh_active_batch_stalled'),macros)
    (src/'fabric.h').write_text(network())
    setup=(here/'sync.c').read_text().split('static struct icc_node nodes')[0].replace('reqs[2]','reqs[6]')
    (src/'spread.c').write_text(mock+'\n'+setup+'\n'+test)
    sp.run(['aarch64-linux-gnu-gcc','-std=gnu11','-O2','-static','-Werror','spread.c','-o','spread'],cwd=src,check=True)
    for size in [6,4,2]:
        sp.run(['qemu-aarch64-static',src/'spread',str(size)],check=True)
print('PASS full path matches five addresses, response flags and MM0 data; two shorter paths test overlap only.')
