"""Read-only comparison from downloaded, pinned sources. Run via python3 verify.py in WSL."""
from pathlib import Path
import csv,hashlib,re,struct,subprocess as sp,tempfile
here=Path(__file__).resolve().parent
project=here.parents[1]
def read(p):return Path(p).read_text(encoding="utf-8")
def get(pat,s):return re.search(pat,s,re.M)[1]
def block(spec,s):
    a=re.search('^'+spec,s,re.M).start()
    return s[a:s.index('\n}',a)+2]
rows=list(csv.DictReader(open("sources.tsv"),delimiter='\t'))
for r in rows:
    b=Path(r['path']).read_bytes()
    assert hashlib.sha1(b'blob %d\0'%len(b)+b).hexdigest()==r['git_blob']
    assert hashlib.sha256(b).hexdigest()==r['sha256']
print("PASS local source integrity",len(rows))
refs=['qing-base','ynk-base','degdag']
qdir=Path("drivers/interconnect/qcom")
files=['drivers/gpu/drm/msm/msm_mdss.c','drivers/soc/qcom/rpmh.c','drivers/soc/qcom/rpmh-rsc.c','drivers/interconnect/core.c','drivers/interconnect/qcom/icc-rpmh.c','drivers/interconnect/qcom/bcm-voter.c','drivers/pmdomain/qcom/rpmhpd.c']
for f in files:
    hashes=[r['git_blob'] for r in rows if r['path'] in [p+'/'+f for p in refs]]
    assert len(hashes)==3 and len(set(hashes))==1,(f,hashes)
    print("PASS identical base",f,hashes[0])
pr=project/'references'
for p in ['oneplus11-mainline-linux','salami-mainline']:
    pats=pr/p/'patches'
    if p.startswith('one'):
        series=[pats/s for s in re.findall(r'patches/(kernel-.*?\.patch)',read(pr/p/'tools/apply-kernel-patches.sh'))]
    else:
        series=[pats/s for s in read(pats/'series').splitlines() if s.endswith('.patch')]
    assert len(series)==(8 if p.startswith("one") else 10)
    changes={name for patch in series for name in re.findall(r'^(?:\+\+\+ b/|--- a/)(\S+)',read(patch),re.M)}
    assert not changes.intersection(files+['drivers/interconnect/qcom/sm8550.c'])
    print("PASS none of seven core files or sm8550.c patched",p,len(series),'patches')
for key in ['bcm_mm0','bcm_mm1']:
    assert len({block("static struct qcom_icc_bcm "+key+" =",read(Path(p)/qdir/'sm8550.c')) for p in refs})==1
    print("PASS identical definition", key)
for p in refs:
    dt=read(Path(p)/'arch/arm64/boot/dts/qcom/sm8550.dtsi')
    mdss=dt.split('compatible = "qcom,sm8550-mdss";')[1].split('interconnect-names')[0]
    assert "MASTER_MDP QCOM_ICC_TAG_ALWAYS" in mdss and "SLAVE_EBI1 QCOM_ICC_TAG_ALWAYS" in mdss
    assert 'qcom,bcm-voters = <&apps_bcm_voter>;' in dt.split('mmss_noc: interconnect@')[1].split('};')[0]
print("PASS MDSS MDP->EBI ALWAYS, MMSS APPS voter, all three SoC bases")
op=Path('op-kernel')
sde=Path('op-modules/vendor/qcom/opensource/display-drivers/msm')
ph=read(sde/'sde_power_handle.c')
assert 'phandle->ib_quota[i] = ib_quota[i]*1000;' in ph
assert 'phandle->ib_quota[i]);' in ph
assert re.search(r'ENABLE_BUS_AB_QUOTA\s+0\b',read(sde/'sde_power_handle.h'))
dtkey=r'qcom,sde-ib-bw-vote = <([^>]+)>;'
dt831=read(project/'build/black-screen-20261210/stock-831-display.dts')
dtgit=read('op-modules/vendor/qcom/proprietary/display-devicetree/display/kalama-sde.dtsi')
mnoc,unused,ebi=tuple(int(v,0) for v in get(dtkey,dt831).split())
assert [mnoc,unused,ebi]==list(map(int,get(dtkey,dtgit).split()))==[2500000,0,800000]
base_ib=int(get(r'#define MIN_IB_BW\s+(\d+)',read(Path('qing-base')/files[0])))//1000
db=read(project/'build/rpmh-field-20261207/stock-rpmh-command-database.txt')
unit,width,vcd,res=struct.unpack('<IHBB',bytes.fromhex(get(r'^0x50030: MM0 \[(.*)\]',db)))
assert (unit,width,vcd)==(1670000,64,4)
assert 'addr=0x50030 data=0x600001df' in read(project/'build/mm-lab-20261213/attended-D/relay.log')
print(f'PASS stock .831 DT & vendor DT IB {mnoc}/{unused}/{ebi} kB/s; mainline {base_ib} kB/s; MM0 unit {unit} width {width} VCD {vcd}')
common=r"""
#include <stdint.h>
#include <stddef.h>
#include <stdio.h>
#include <stdbool.h>
#include <string.h>
typedef uint64_t u64;
typedef uint32_t u32;
#define BIT(i) (1U<<(i))
#define GENMASK(h,l) ((~0U>>(31-(h)))&(~0U<<(l)))
#define u32_encode_bits(x,m) (((u32)(x)<<__builtin_ctz(m))&(m))
#define cpu_to_le32(x) ((u32)(x))
#define max(a,b) ((a)>(b)?(a):(b))
#define max_t(t,a,b) max((t)(a),(t)(b))
#define do_div(x,y) ((x)/=(y))
struct tcs_cmd { u32 addr, data; bool wait; };
struct icc_node {void *data; u32 init_avg,init_peak;};
struct qcom_icc_node {u64 sum_avg[3],max_peak[3];u32 buswidth,channels;bool perf_mode[3];};
struct qcom_icc_bcm {struct qcom_icc_node *nodes[1];int num_nodes;u64 vote_x[3],vote_y[3],vote_scale;u32 enable_mask,perf_mode_mask;bool keepalive,keepalive_early;struct {u32 width,unit;} aux_data;};
"""
test=r"""
static void run(const char *label, bool init, bool early, u32 tag,u32 avg,u32 peak) {
 struct qcom_icc_node n={.channels=CHANNELS,.buswidth=BUSWIDTH};
 struct icc_node node={.data=&n};
 struct qcom_icc_bcm b={.num_nodes=1,.nodes={&n},.vote_scale=1000,.keepalive_early=early,.aux_data={WIDTH,UNIT}};
 u32 a=0,p=0;
 qcom_icc_aggregate(&node,tag,avg,peak,&a,&p);
 AGGREGATE;
 printf("%s", label);
 for (int bucket=0;bucket<3;bucket++) {
  struct tcs_cmd c;
  tcs_cmd_gen(&c,b.vote_x[bucket],b.vote_y[bucket],0x50030,true,true);
  printf(" %08x", c.data);
 }
 puts("");
}
int main(void) {
 run("early_init",true,true,0,0,0);
 run("splash_before_sync",true,true,0,3000000,3000000);
 run("splash_after_sync",false,false,0,3000000,3000000);
 run("zero_after_sync",false,false,0,0,0);
 run("mainline_mdp",false,false,7,0,MAINLINE_IB);
 run("stock_mnoc",false,false,0,0,STOCK_IB);
 run("stock_mnoc_active_only_hypothetical",false,false,3,0,STOCK_IB);
 return 0;
}
"""
for label in ['op-kernel','qing-base']:
    root=Path(label)
    stock=label=='op-kernel'
    k=read(root/qdir/('kalama.c' if stock else 'sm8550.c'))
    node=block('static struct qcom_icc_node qns_mem_noc_hf =',k)
    w,ch=[int(get(r'\.'+x+r' = (\d+)',node)) for x in ('buswidth','channels')]
    assert (w,ch)==(32,2)
    bcm=read(root/qdir/'bcm-voter.c')
    icc=read(root/qdir/'icc-rpmh.c')
    assert 'bcm->vote_scale = 1000;' in icc
    tcs=read(root/'include/soc/qcom/tcs.h')
    # Macro definitions only. The kernel structs above model fields read or written in these four functions.
    defs='\n'.join(re.findall(r'^#define BCM_TCS_CMD[^\n]*(?:\n[\t ][^\n]*)*',tcs,re.M))
    code=common+read(root/'include/dt-bindings/interconnect/qcom,icc.h')+'\n'+defs+'\n'
    code+=block("int qcom_icc_aggregate\\(",icc)+'\n'
    for f in [r'static u64 bcm_div\(',r'static void bcm_aggregate\(',r'static inline void tcs_cmd_gen\(']:
        code+=block(f,bcm)+'\n'
    code+=test.replace("AGGREGATE","bcm_aggregate(&b,init)" if stock else "bcm_aggregate(&b)").replace('BUSWIDTH',str(w)).replace('CHANNELS',str(ch)).replace('WIDTH',str(width)).replace('UNIT',str(unit)).replace('MAINLINE_IB',str(base_ib)).replace('STOCK_IB',str(mnoc))
    with tempfile.TemporaryDirectory() as tmp:
        src=Path(tmp)/'probe.c'; exe=Path(tmp)/'probe'
        src.write_text(code)
        sp.run(['aarch64-linux-gnu-gcc','-static','-O2','-Wall','-Werror',str(src),'-o',str(exe)],check=True)
        lines=sp.check_output(['qemu-aarch64-static',str(exe)],text=True).splitlines()
    print(label,'independent MM0 at VCD tail, AMC/WAKE/SLEEP arithmetic only')
    print('\n'.join(lines))
    data={l.split()[0]:l.split()[1:] for l in lines}
    assert data['zero_after_sync']==['40000000']*3
    assert data['mainline_mdp']==['600001df']*3
    assert data['stock_mnoc']==['60000bb2']*3
    if stock:
        assert data['early_init']==data['splash_before_sync']==['6fa03e80']*3
        assert data['splash_after_sync']!=data['early_init']
        assert all(int(w,16)&0x20000000 for w in data['splash_after_sync'])

print('PASS no hardware, timing, competing clients, PM transitions, IRQ or actual command submission simulated')


# Separate comparison of vendor and degdag static QoS, and actual D/E records.
kal=read(op/qdir/'kalama.c')
deg=read(Path('degdag')/qdir/'sm8550.c')
base=read(Path('qing-base')/qdir/'sm8550.c')
for name in ['qnm_mdp','qnm_video']:
    a=block('static struct qcom_icc_qosbox '+name+'_qos =',kal)
    b=block('static struct qcom_icc_node '+name+' =',deg)
    c=block('static struct qcom_icc_node '+name+' =',base)
    def cfg(s):
        return [int(x.strip(),0) for x in get(r'offsets = \{ ([^}]+) \}',s).split(',')]+[int(get(r'\.'+k+r' = (\d+)',s)) for k in ['num_ports','prio','urg_fwd','prio_fwd_disable']]
    assert cfg(a)==cfg(b) and 'qosbox' not in c
    print('PASS stock/degdag QoS matching',name,cfg(a))
assert '.keepalive_early = true' in block('static struct qcom_icc_bcm bcm_mm0 =',kal)
assert 'keepalive' not in block('static struct qcom_icc_bcm bcm_mm1 =',kal)
assert 'qcom_icc_rpmh_sync_state' in kal
assert 'qcom_icc_get_bw_stub' in read(op/qdir/'icc-rpmh.c')
assert 'provider->get_bw' not in read(Path('qing-base')/qdir/'icc-rpmh.c')
assert 'provider->get_bw' in read('qing-base/drivers/interconnect/core.c')
for stage in ['D','E']:
    path=project/'build/mm-lab-20261213'/('attended-'+stage)
    logs=read(path/('after-idle.log' if stage=='D' else 'after-history.log')).splitlines()
    vv=[l.split() for l in logs if ' mdss vote 0x50030 ' in l]
    ix=max(i for i,r in enumerate(vv) if r[5]=='0x40000000')
    idle,wake=vv[ix:ix+2]
    assert idle[6]==('0x40000000' if stage=='D' else '0x60004001')
    assert wake[5:7]==['0x600001df']*2
    print(stage,'idle target, sent, wake sent:',idle[5],idle[6],wake[6])
    if stage=='D':
        assert 'addr=0x50030 data=0x600001df msgid=0x10108 status=0x101' in read(path/'relay.log')
    else:
        ack=next(l.split() for l in logs if 'irq-rr 0x50030 0x600001df 0x10101' in l and int(l.split()[0])>int(wake[0]))
        assert int(ack[0])-int(ack[-1])==44850
print('PASS D missing completion bit, E IRQ recorded at +44850 ns')
