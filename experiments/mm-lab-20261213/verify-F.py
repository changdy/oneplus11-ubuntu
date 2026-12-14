from pathlib import Path
import hashlib, re, subprocess,sys
o=Path(__file__).resolve().parent
w=Path(sys.argv[1])
d,e=w/'final-D',w/'final-F'
def sha(f):return hashlib.sha256(f.read_bytes()).hexdigest()
assert __debug__
for p in [d,e]:subprocess.run(['sha256sum','--strict','--quiet','-c','SHA256SUMS'],cwd=p,check=True)
for f in ['Module.symvers','lab-modules.patch','base.patch','kernel.patch','modules.patch','salami.dtb','modules/qcom-iris.ko','modules/msm.ko','fixed.cpio','handoff']:
    assert sha(d/f)==sha(e/f),f
def diffset(p):
    return {s.split()[0]:s for s in (p/'lab-kernel.patch').read_text().split('diff --git ')[1:]}
before,after=diffset(d),diffset(e)
assert set(before)==set(after) and {k for k in before if before[k]!=after[k]}=={'a/drivers/interconnect/qcom/bcm-voter.c'}
assert not re.search(r'warning:|error:|^ERROR:',(w/'final-F.log').read_text(),re.M)
assert (e/'lab-F/kernel.config').read_bytes()==(d/'lab-D/kernel.config').read_bytes()
expected='395c5158a074ff128c019528861f774d0505a6ba69379d807fcfbb4e62e2ab45'
assert sha(e/'lab-F/boot.img')==expected and 'boot: Successfully verified' in (e/'lab-F/evidence/avb.txt').read_text()
assert (o/'qemu-F.log').read_text().count('write map checked')==4 and expected in (o/'qemu-F.log').read_text()
assert 'PASS 15 MDSS' in (o/'func-F.log').read_text() and 'PASS 256 simulated' in (o/'func-F.log').read_text()
assert '191889309926 ns MM0: 40000000 -> 60004001' in (o/'replay-D-DEF.log').read_text()
assert (o/'replay-E-DEF.log').read_text().count('PASS 44 votes, 0 differences')==2
assert (o/'commit-BDEF.log').read_text().count('PASS no plane programming')==3
assert (o/'replay-D-DEF.log').read_text().count('PASS 39 votes, 1 differences')==2
print('PASS D and F: same modules, initramfs, device tree, symbols, configuration. Only bcm-voter.c differs.')
print('PASS packaged boot',expected,'notes',sha(e/'kernel.notes'))
print((e/'build-ids').read_text().strip())
