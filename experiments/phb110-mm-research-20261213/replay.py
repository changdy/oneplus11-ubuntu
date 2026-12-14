#!/usr/bin/env python3
"""Run from the repo in SalamiBuild-Ubuntu. Only private temporary files change."""
from pathlib import Path
import hashlib
import re
import runpy
import shutil
import struct
import subprocess as sp
import tempfile

here = Path(__file__).resolve().parent
k = Path('/opt/salami-build/boot-repro-20261213/port1/kernel')
base = Path('build/rpmh-boot-pack-20261212').resolve()
db = Path('build/rpmh-field-20261207/stock-rpmh-command-database.txt').read_text()
core = (k / 'drivers/interconnect/core.c').read_text()
q = Path('drivers/interconnect/qcom')
gen = runpy.run_path('scripts/probes/test-salami-mm-boot.py')
fixture = Path('scripts/probes/test-salami-mm-boot.c').read_text().split('static struct bcm_voter voter;')[0]
fixture = fixture.replace('static void deliver(', 'static u32 addr_seq[128];\nstatic void deliver(')
fixture = fixture.replace('active_writes++;', 'assert(active_writes<128); addr_seq[active_writes++]=cmd[0].addr;')
assert 'addr_seq[active_writes++]' in fixture
assert fixture.count('if (active_result) {')==1
fixture = fixture.replace('if (active_result) {','if (active_result && cmd[0].addr==0x50030) {')
versions = {'c':'c88d066b82f44ddda3d54293e458fbf28d3064499201a81bbdc57eb595962bef',
            'd':'fb242e7ce736dd9beca71bb4f5227c337ae76bca5359dc57b025784dbcf0a776'}


def func(src, name):
    return gen['extract'](src, rf'^[^#/\s][^\n;]*\b{name}\([^;{{}}]*?\)\n\{{')


def fabric():
    src = (k/q/'sm8550.c').read_text()
    bindings = (k/'include/dt-bindings/interconnect/qcom,sm8550-rpmh.h').read_text()
    ids = dict(re.findall(r'^#define\s+(\w+)\s+(\d+)', bindings, re.M))
    block = gen['extract'](src, r'^static struct qcom_icc_node \* const mmss_noc_nodes\[\] =')
    order = {int(ids[m]):n for m,n in re.findall(r'\[(\w+)\] = &(\w+)',block)}
    names = [order[i] for i in range(13)]
    assert [names[i] for i in [3,5,10,11]] == ['qnm_mdp','qnm_video','qns_mem_noc_hf','qns_mem_noc_sf']
    out = []
    for name in names:
        node = gen['extract'](src, rf'^static struct qcom_icc_node {name} =')
        ch,w = (int(re.search(r'\.'+key+r' = (\d+)',node)[1]) for key in ['channels','buswidth'])
        out.append(f'static struct qcom_icc_node {name}={{.channels={ch},.buswidth={w}}};')
    for i in [0,1]:
        bcm = gen['extract'](src, rf'^static struct qcom_icc_bcm bcm_mm{i} =')
        m = re.search(rf'^(0x\w+): MM{i} \[(.*)\]',db,re.M)
        unit,width,vcd,_ = struct.unpack('<IHBB',bytes.fromhex(m[2]))
        assert (unit,width,vcd)==(1670000,64,4)
        out.append(bcm.replace('= {', f'= {{ .addr={m[1]}, .vote_scale=1000, .aux_data={{{unit},{width},{vcd},0}},',1)+';')
    out.append('static struct qcom_icc_node *fabric[]={&'+',&'.join(names)+'};')
    out.append('static struct qcom_icc_bcm *resources[]={&bcm_mm0,&bcm_mm1};')
    return '\n'.join(out)


def compile_version(td, label):
    src = td / label
    (src/q).mkdir(parents=True)
    for name in ['bcm-voter.c','icc-rpmh.c']:
        shutil.copyfile(k/q/name,src/q/name)
    patch = base / f'mm-pair-{label}-artifacts/candidate-full-source.patch'
    assert hashlib.sha256(patch.read_bytes()).hexdigest() == versions[label]
    sp.run(['git','apply','--include=drivers/interconnect/qcom/*',patch],cwd=src,check=True)
    driver = (src/q/'icc-rpmh.c').read_text()
    voter = (src/q/'bcm-voter.c').read_text()
    config = (k/q/'icc-rpmh.h').read_text()
    if label=='d':
        header = gen['generate_header'](voter,config)
    else:
        fields = [gen['extract'](config,rf'^struct {n} \{{')+';' for n in ['bcm_db','qcom_icc_node','qcom_icc_bcm']]
        fields.append(gen['extract'](voter,r'^struct bcm_voter \{').replace('struct mutex lock;', 'int lock;')+';')
        defs = re.findall(r'^#define (?:MAX_BCMS|MAX_VCD|MAX_BCM_PER_NODE)\b.*',config,re.M)
        functions = ['cmp_vcd','bcm_div','bcm_aggregate_mask','bcm_aggregate','tcs_cmd_gen',
                     'tcs_list_gen','qcom_icc_bcm_voter_add','qcom_icc_bcm_voter_commit']
        header = '\n'.join(defs + fields + [func(voter,n) for n in functions])
    (src/'under-test.h').write_text(header)
    qcom = [func(driver,n) for n in ['qcom_icc_pre_aggregate','qcom_icc_aggregate','qcom_icc_set']]
    generic = [func(core,n) for n in ['aggregate_requests','apply_constraints','icc_set_bw','icc_node_add','icc_sync_state']]
    (src/'icc.h').write_text('\n'.join(qcom+generic))
    (src/'fabric.h').write_text(fabric())
    (src/'main.c').write_text(fixture+'\n'+(here/'sync.c').read_text())
    flags=['-DREPAIRED'] if label=='d' else []
    sp.run(['aarch64-linux-gnu-gcc','-std=gnu11','-O2','-static','-Werror',*flags,'main.c','-o','run'],cwd=src,check=True)
    return src/'run'


if __name__=='__main__':
    if not __debug__:
        raise RuntimeError('Do not disable checks')
    assert sp.check_output(['git','-C',k,'rev-parse','HEAD^{tree}'],text=True).strip()=='96b2b129a6d82954c843d89fb82fee214516cb0b'
    assert not sp.check_output(['git','-C',k,'diff','HEAD','--','drivers/interconnect','include/dt-bindings/interconnect'])
    with tempfile.TemporaryDirectory() as tmp:
        paths = {label:compile_version(Path(tmp),label) for label in versions}
        cases = {'c':[0,5,6], 'd':[0,1,2,3,4,7]}
        outputs = {}
        for label,exe in paths.items():
            for case in cases[label]:
                print(f'=== {label.upper()} scenario {case}',flush=True)
                result=sp.check_output(['qemu-aarch64-static',exe,str(case)],text=True)
                print(result,end='',flush=True)
                outputs[label,case]=result
        assert outputs['c',0]==outputs['d',0]
        print('PASS 9 cases. Mock RPMh always succeeds except for one MM0 error in D case 7. No hardware model.')
