#!/usr/bin/env python3
"""Check A/B/C identity and reject cross-pairing. Run from repo in SalamiBuild-Ubuntu."""
import hashlib, os, re, runpy, subprocess, sys, shutil, tempfile
from pathlib import Path

if not __debug__:
    raise ValueError("Assertions required")
out=Path(__file__).resolve().parent
work=Path(sys.argv[1])
base=Path(sys.argv[2])
p={label:work/('final-'+label) for label in 'ABC'}
def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()
def verify(root):
    subprocess.run(['sha256sum','--quiet','--strict','-c','SHA256SUMS'],cwd=root,check=True)
def same(name, *labels):
    assert len({sha(p[label]/name) for label in labels})==1, name

for label,root in p.items():
    verify(root)
    assert sha(root/'salami.dtb')==sha(Path('build/mm-recovery-20261213/mm1/salami.dtb'))
    assert not re.search(r'warning:|error:|^ERROR:',root.with_suffix('.log').read_text(),re.M)
    assert sha(root/'lab-kernel.patch')!=sha(root/'kernel.patch')
    if label!='C':
        assert (root/'SHA256SUMS').read_bytes()==(work/('measure-'+label)/'SHA256SUMS').read_bytes()
    assert (root/f'lab-{label}'/'kernel.config').read_bytes()==(work/'reference/repaired/kernel.config').read_bytes()
    assert 'boot: Successfully verified' in (root/f'lab-{label}/evidence/avb.txt').read_text()
    sym=(root/'Module.symvers').read_text().splitlines(keepends=True)
    assert len([row for row in sym if 'salami_mm_frame_done' in row])==1
    assert ''.join(row for row in sym if 'salami_mm_frame_done' not in row)==(base/'work/kernel-build/Module.symvers').read_text()
    undef=subprocess.check_output(['aarch64-linux-gnu-nm','-u',root/'modules/msm.ko'],text=True)
    exports={line.split()[1] for line in sym}
    assert 'salami_mm_frame_done' in undef
    assert all(line.split()[1] in exports for line in undef.splitlines() if line.split()[0]=='U')
    assert (out/f'qemu-{label}.log').read_text().count('write map checked')==4
    logs=(out/f'func-{label}.log').read_text()
    assert 'PASS 15 MDSS' in logs
    expect='40000000' if label=='C' else '60004001'
    assert 'idle MM0='+expect+' MM1=60000001' in logs
    print(label,sha(root/f'lab-{label}/boot.img'),sha(root/'kernel.notes'))
    print((root/'build-ids').read_text().strip())
for name in ('salami.dtb','modules/qcom-iris.ko','Module.symvers','kernel.patch','base.patch','modules.patch'):
    same(name,'A','B','C')
same('lab-kernel.patch','A','B')
for name in ('lab-modules.patch','modules/msm.ko','fixed.cpio','handoff'):
    same(name,'B','C')
assert len({sha(v/'kernel.notes') for v in p.values()})==3
assert len({sha(v/f'lab-{l}/boot.img') for l,v in p.items()})==3
def changes(a,b,patch):
    def parse(v):
        return {block.split()[0]:block for block in (p[v]/patch).read_text().split("diff --git ")[1:]}
    x,y=parse(a),parse(b)
    return [k for k in x.keys()|y.keys() if x.get(k)!=y.get(k)]
assert changes('A','B','lab-modules.patch')==['a/drivers/gpu/drm/msm/msm_mdss.c']
assert changes('B','C','lab-kernel.patch')==['a/drivers/interconnect/qcom/bcm-voter.c']
print('PASS A/B kernel patch identical; only MDSS changed. B/C modules and initramfs identical; only BCM voter changed.')
gen=runpy.run_path('scripts/prepare-phb110-lab.py')
for label,wrong in [('A','B'),('B','A'),('C','A')]:
    try: gen['assemble'](label,Path('config/phb110-iris-v3'),p[wrong]/'modules',work/'reference/repaired/kernel.config',base/'stock.cpio')
    except ValueError as e: assert 'msm.ko' in str(e)
    else: raise AssertionError('accepted wrong module')
print('PASS lab assembly rejected three incorrect module combinations.')
verify(work/'control')
assert (work/'control/SHA256SUMS').read_bytes()==(work/'reference/SHA256SUMS').read_bytes()
assert sha(out/'baseline-cf08fba5.img')==sha(work/'control/repaired/boot.img')=='cf08fba56d73bfd83775a9b5024257a1fdabde0c12818faf3844eca1898d2071'
print('PASS stock rebuild with modified scripts byte-identical to pre-change and installed image archive.')
