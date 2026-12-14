"""Offline comparison for the 2026-12-13 D/G pair and archived evidence."""
from pathlib import Path
import hashlib
import re
import runpy
import subprocess as sp
import sys

if not __debug__:
    raise RuntimeError("enable assertions")
o=Path(__file__).resolve().parent
work,base=map(Path,sys.argv[1:3])
d,g=work/'final-D',work/'final-G'
def sha(f):
    return hashlib.sha256(f.read_bytes()).hexdigest()
def changes(pkg, name):
    return {s.split()[0]:s for s in (pkg/name).read_text().split('diff --git ')[1:]}
def logs(name):
    return (o/(name+'.log')).read_text()
for pkg in (d,g):
    sp.run(['sha256sum','--quiet','--strict','-c','SHA256SUMS'],check=True,cwd=pkg)
for f in ['Module.symvers','base.patch','kernel.patch','modules.patch','salami.dtb','modules/qcom-iris.ko']:
    assert sha(d/f)==sha(g/f),f
for name,file in [('lab-modules.patch','drivers/gpu/drm/msm/msm_mdss.c'),
                  ('lab-kernel.patch','drivers/interconnect/qcom/bcm-voter.c')]:
    before,after=changes(d,name),changes(g,name)
    assert {k for k in before.keys()|after.keys() if before.get(k)!=after.get(k)}=={'a/'+file}
assert not re.search(r'warning:|error:|^ERROR:',(work/'final-G.log').read_text(),re.M)
assert sha(g/'lab-G/kernel.config')==sha(d/'lab-D/kernel.config')
assert sha(g/'modules/msm.ko')==sha(work/'cal-G/modules/msm.ko')
expected='b5a658f22561aee88df814841b1513f5ba2a57dc63ba86f7debd3b25103ba3f0'
assert sha(g/'lab-G/boot.img')==expected
assert 'boot: Successfully verified' in (g/'lab-G/evidence/avb.txt').read_text()
symbols={row.split()[1] for row in (g/'Module.symvers').read_text().splitlines()}
undefined=sp.check_output(['aarch64-linux-gnu-nm','-u',g/'modules/msm.ko'],text=True)
assert all(line.split()[1] in symbols for line in undefined.splitlines() if line.split()[0]=='U')
assert 'salami_mm_frame_done' in undefined
print('PASS D to G: only msm_mdss.c and bcm-voter.c, same config, DTB, Iris, module ABI; external symbols resolved')
def normalize(pkg):
    data=(pkg/'handoff').read_bytes()
    stage=data.split(b"<<'SALAMI_MM_STAGE' || return 1\n")[1].split(b'\nSALAMI_MM_STAGE\n')[0]+b'\n'
    first=sha(pkg/'modules/msm.ko').encode()
    second=hashlib.sha256(stage).hexdigest().encode()
    assert data.count(first)==3 and data.count(second)==1
    return data.replace(first,b'MSM').replace(second,b'STAGE')
assert normalize(d)==normalize(g)
gen=runpy.run_path('scripts/prepare-phb110-lab.py')
v3=Path('config/phb110-iris-v3')
cfg=g/'lab-G/kernel.config'
cpio=base/'stock.cpio'
handoff,archive=gen['assemble']('G',v3,g/'modules',cfg,cpio)
assert handoff==(g/'handoff').read_bytes() and archive==(g/'fixed.cpio').read_bytes()
for v in "ABCDEF":
    for variant,wrong in [('G',work/('final-'+v)),(v,g)]:
        try:gen['assemble'](variant,v3,wrong/'modules',cfg,cpio)
        except ValueError as exc:assert 'msm.ko' in str(exc)
        else:raise AssertionError('mixed modules')
try:runpy.run_path('scripts/prepare-salami-mm-boot.py')['render'](v3,g/'modules',cfg)
except ValueError as exc:assert 'msm.ko' in str(exc)
else:raise AssertionError('G module accepted as installed')
print('PASS independent calibration reproduced. Handoff differs only in MSM and stage hashes; 12 cross-pairings and production mix rejected.')
dtc=base/'work/kernel-build/scripts/dtc/dtc'
dt=sp.check_output([dtc,'-qqq','-I','dtb','-O','dts',g/'salami.dtb'],text=True)
block=dt.split('display-subsystem@ae00000 {')[1].split('display-controller@ae01000 {')[0]
assert 'interconnects = <0xc3 0x03 0x07 0x08 0x01 0x07 0x07 0x02 0x03 0x3f 0x0d 0x03>;' in block
assert 'interconnect-names = "mdp0-mem", "cpu-cfg";' in block
print('PASS DTB: MDP -> EBI tag 7 and CPU -> DISPLAY_CFG tag 3')
assert 'PASS 15 MDSS' in logs('regression-G-G')
assert 'first runtime idle MM0=40000000' in logs('regression-G-G')
assert logs('order-DG').count('PASS 80 suspend')==2
assert logs('commit-BDEFG').count('swap=0 unpowered_tail=0 refs=0')==8
assert logs('qemu-G').count('write map checked')==4 and expected in logs('qemu-G')
assert 'G\nPASS 39 votes, 0 differences. Forced timeout propagated.' in logs('replay-D-DEFG')
assert 'G\ndifference at 196574038512 ns MM0: 60004001 -> 40000000' in logs('replay-E-DEFG')
parts=logs('paths-DG').split('Testing G\n')
assert len(parts)==2 and all('PASS 16 cycles' in p for p in parts)
assert 'PASS CN1 preflight rejection' in parts[1]
wake=lambda p:[r for r in p.splitlines() if 'resume  #' in r]
assert len(wake(parts[0]))==4 and wake(parts[0])==wake(parts[1])
actual=re.findall(r'MM boot requested cmd=\d+ addr=(0x\w+) data=(0x\w+) rr=(\d)',(o/'attended-D/relay.log').read_text())
assert len(actual)==5
model=re.findall(r'(\w+)=(\w+)/(\d)',wake(parts[1])[0])
assert [(int(a,16),w) for a,b,w in model]==[(int(a,16),w) for a,b,w in actual]
assert int(model[3][1],16)==int(actual[3][1],16)==0x600001df
print('PASS wake batch identical in both models. Five addresses, RR flags and MM0 value agree with D field record.')
if '--repeat' in sys.argv:
    second=work/'repeat-G'
    sp.run(['sha256sum','--quiet','--strict','-c','SHA256SUMS'],check=True,cwd=second)
    assert sha(second/'SHA256SUMS')==sha(g/'SHA256SUMS')
    print('PASS two independent complete builds, matching manifests and boot images')
print('PASS G boot',expected,'notes',sha(g/'kernel.notes'))
print((g/'build-ids').read_text().strip())
