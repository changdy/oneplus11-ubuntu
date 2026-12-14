from pathlib import Path
import hashlib, runpy, sys, subprocess, re
o=Path(__file__).resolve().parent
work,base=map(Path,sys.argv[1:])
d,b=work/'final-D',work/'final-B'
def sha(f):return hashlib.sha256(f.read_bytes()).hexdigest()
def same(p):assert sha(b/p)==sha(d/p),p
assert __debug__
for pkg in [b,d]:
    subprocess.run(['sha256sum','--quiet','--strict','-c','SHA256SUMS'],check=True,cwd=pkg)
for f in ['Module.symvers','lab-kernel.patch','base.patch','kernel.patch','modules.patch','salami.dtb','modules/qcom-iris.ko']:
    same(f)
def diffset(p):
    return {s.split()[0]:s for s in (p/'lab-modules.patch').read_text().split('diff --git ')[1:]}
before,after=diffset(b),diffset(d)
assert {k for k in before.keys()|after.keys() if before.get(k)!=after.get(k)}=={'a/drivers/gpu/drm/msm/msm_kms.c','a/drivers/gpu/drm/msm/disp/dpu1/dpu_kms.c'}
assert not re.search(r'warning:|error:|^ERROR:',(work/'final-D.log').read_text(),re.M)
assert (d/'lab-D/kernel.config').read_bytes()==(b/'lab-B/kernel.config').read_bytes()
assert (d/'modules/msm.ko').read_bytes()==(work/'cal-D/modules/msm.ko').read_bytes()
expected='5259ab0f230267cbdc6e109c8a09f2848557b1b6b950504726777fc18f82a4b7'
assert sha(d/'lab-D/boot.img')==expected
assert 'boot: Successfully verified' in (d/'lab-D/evidence/avb.txt').read_text()
symbols={row.split()[1] for row in (d/'Module.symvers').read_text().splitlines()}
undefined=subprocess.check_output(['aarch64-linux-gnu-nm','-u',d/'modules/msm.ko'],text=True)
assert all(line.split()[1] in symbols for line in undefined.splitlines() if line.split()[0]=='U')
assert 'salami_mm_frame_done' in undefined
assert (o/'qemu-D.log').read_text().count('write map checked')==4 and expected in (o/'qemu-D.log').read_text()
assert 'PASS 15 MDSS' in (o/'func-D.log').read_text()
assert (o/'commit-D.log').read_text().count('swap=0 unpowered_tail=0 refs=0')==2
gen=runpy.run_path('scripts/prepare-phb110-lab.py')
for variant,wrong in [('D',b),('C',d),('B',d),('A',d)]:
    try:gen['assemble'](variant,Path('config/phb110-iris-v3'),wrong/'modules',d/'lab-D/kernel.config',base/'stock.cpio')
    except ValueError as exc:assert 'msm.ko' in str(exc)
    else:raise AssertionError('accepted wrong msm.ko')
print('PASS D and B: identical kernel patch, device tree, symbols, configuration and Iris. Only msm_kms.c and dpu_kms.c changed.')
print('PASS module digest from separate calibration reproduced. Four mixed module pairs rejected.')
print('PASS packaged boot',expected,'notes',sha(d/'kernel.notes'))
print((d/'build-ids').read_text().strip())
