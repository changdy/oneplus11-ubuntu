from pathlib import Path
import hashlib, re, subprocess,sys
o=Path(__file__).resolve().parent
w=Path(sys.argv[1])
d,e=w/'final-D',w/'final-E'
def sha(f):return hashlib.sha256(f.read_bytes()).hexdigest()
assert __debug__
for p in [d,e]:subprocess.run(['sha256sum','--strict','--quiet','-c','SHA256SUMS'],cwd=p,check=True)
for f in ['Module.symvers','lab-modules.patch','base.patch','kernel.patch','modules.patch','salami.dtb','modules/qcom-iris.ko','modules/msm.ko','fixed.cpio','handoff']:
    assert sha(d/f)==sha(e/f),f
def diffset(p):
    return {s.split()[0]:s for s in (p/'lab-kernel.patch').read_text().split('diff --git ')[1:]}
before,after=diffset(d),diffset(e)
assert set(before)==set(after) and {k for k in before if before[k]!=after[k]}=={'a/drivers/interconnect/qcom/bcm-voter.c'}
assert not re.search(r'warning:|error:|^ERROR:',(w/'final-E.log').read_text(),re.M)
assert (e/'lab-E/kernel.config').read_bytes()==(d/'lab-D/kernel.config').read_bytes()
expected='d7ee853dfd750c4ee5a5c87700e971fdc9b0624ce6e7decaccacc0cbb86dfd6f'
assert sha(e/'lab-E/boot.img')==expected and 'boot: Successfully verified' in (e/'lab-E/evidence/avb.txt').read_text()
assert (o/'qemu-E.log').read_text().count('write map checked')==4 and expected in (o/'qemu-E.log').read_text()
assert 'PASS 15 MDSS' in (o/'func-E.log').read_text() and 'PASS MM0 once' in (o/'func-E.log').read_text()
assert '191889309926 ns MM0: 40000000 -> 60004001' in (o/'idle-replay.log').read_text()
print('PASS D and E: same modules, initramfs, device tree, symbols, configuration. Only bcm-voter.c differs.')
print('PASS packaged boot',expected,'notes',sha(e/'kernel.notes'))
print((e/'build-ids').read_text().strip())
