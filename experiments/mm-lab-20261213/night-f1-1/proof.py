"""Reconstruct PHB110 F1.1 results from local captures. No device access."""
import hashlib, re, sys, uuid
import runpy
from pathlib import Path
from collections import Counter
root=Path('build/mm-lab-20261213/night-f1-1')
f1=runpy.run_path('scripts/phb110-mdss-idle.py')
assert __debug__
assert hashlib.sha256(Path('scripts/phb110-mdss-idle.py').read_text().encode()).hexdigest()=='c046d3790c320882939d4bcf2e4b0c973c24193ac699f8464f1a3c1c8bc613a5'
n=int(sys.argv[1])
assert n in range(6)
expected='395c5158a074ff128c019528861f774d0505a6ba69379d807fcfbb4e62e2ab45'
baseline=(root/'r1/pre-readback.log').read_text().splitlines()
assert len(baseline)==16 and all(t in (root/'installed.log').read_text().splitlines() for t in baseline)
base_err=Counter(t.strip() for t in (root/'baseline-errors.log').read_text().splitlines())
unique=set()
relay=(root/'relay.log').read_text(errors='replace')
for label in ['r1']+[f'v{i}' for i in range(1,n+1)]:
 d=root/label
 text=lambda f:(d/f).read_text().strip()
 boot=str(uuid.UUID(text('boot-id')))
 assert text('passed')==boot and boot not in unique and '# verified boot '+boot in relay
 unique.add(boot)
 if label=='v1':assert text('original-id')==(root/'r2/boot-id').read_text().strip()
 elif label!='r1':assert text('original-id')==previous
 previous=boot
 assert text('boot-attempt')==expected
 for key in ('current-slot: a','unlocked: yes','slot-unbootable:a: no','slot-successful:a: yes','product: kalama','is-userspace: no'):
  assert key in text('fastboot.log').splitlines()
 assert text('fastboot.log').count('OKAY')==2
 assert text('readback.log').splitlines()==baseline
 assert 'boot='+boot+' kernel=phb110-lab-f notes_sha256='+f1['NOTES'] in text('postcheck.log')
 assert 'loaded msm '+f1['MSM'] in text('postcheck.log')
 for msg in ('PASS MDSS held, no stall signatures','readonly_ufs_probe=65536 bytes','PASS installed and runtime Iris files','PASS COS15 831'):
  assert msg in text('postcheck.log')
 before=f1['history'](text('before.log'))
 after=f1['history'](text('after.log'))
 assert before==after[:len(before)]
 boundary=f1['ready'](before)
 delta=[r for r in after if r.ns>boundary and r.addr==f1['MM0'] and r.event=='vote']
 assert len(delta)>=2
 off,wake=delta[:2]
 assert wake.ns-off.ns>=2_000_000_000
 f1['transition'](after[:after.index(wake)],boundary,True)
 f1['transition'](after,off.ns,False)
 low_delay=f1['receipt'](after,off,1)[0]
 high_delay=f1['receipt'](after,wake,0)[0]
 log=text('unit.log')
 assert log.count('MM0 t=')==2
 for v,delay in ((off,low_delay),(wake,high_delay)):
  assert f'MM0 t={v.ns} {v.a:#x}->{v.b:#x} ack_ns={delay}' in log
 age,kms,dsi,brightness=map(int,re.search(r'PASS F1\.1 suspended_ms=(\d+) kms=(\d+) dsi=(\d+) brightness=(\d+) control=on',log).groups())
 assert min(kms,dsi,brightness)>0 and age>=2000
 assert 'salami-f1-1-'+boot[:8]+'.service: Deactivated successfully.' in log
 assert 'readonly_ufs_probe=65536 bytes' in text('health.log') and "'dstate_threads': []" in text('health.log')
 assert "'failed_units': []" in text('health.log')
 assert all(text(s+'-alerts.log')=='clear' for s in ('boot','before','after'))
 assert text('boot-errors.log')==text('before-errors.log')==text('after-errors.log')
 now=Counter(t.strip() for t in text('after-errors.log').splitlines())
 new=[s[:85] for s in now if s not in base_err]
 extra=sum((now-base_err).values())
 samples=text('display.log').splitlines()
 lit=next(s for s in samples if re.search('dpms=On enabled=enabled light=[1-9][0-9]* control=on pm=active class=greeter greetd=active phoc=1 phrog=1',s))
 assert 'dpms=Off enabled=disabled control=' not in samples[-1] and 'dpms=Off enabled=disabled' in samples[-1]
 frame=next(r.ns for r in before if r.event=='dsi-frame')/1e9
 last=[r.ns for r in before if r.event=='vote' and r.addr==f1['MM0']][-1]/1e9
 handoff=next(r.ns for r in before if r.event=='runtime-ready')/1e9
 print('SUMMARY',label,boot[:8],lit.split('up=')[-1].split()[0],round(frame,3),round(last,3),round(handoff,3),age,kms,dsi,brightness,low_delay,high_delay,len(new),extra)
 if new:print('DELTA',new)
if n==5 and (root/'return/passed').exists():
 d=root/'return'
 new=text('boot-id')
 assert new==text('passed') and new not in unique and text('original-id')==previous
 assert '# verified boot '+new in relay and new in text('installed.log')
 assert all(t in text('installed.log').splitlines() for t in baseline)
 assert 'readonly_ufs_probe=65536 bytes' in text('installed.log')
 assert 'dpms=On enabled=enabled' in text('display.log')
 assert 'dpms=Off enabled=disabled' in text('display.log')
 print('RESTORED',new[:8],'all 16 checksums')
