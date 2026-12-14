"""Check both batches without overwriting first batch's counts or manifest."""
from pathlib import Path
import csv,hashlib,re,runpy,statistics
assert __debug__
here=Path(__file__).resolve().parent
prev=here.parent/'attended-1010'
def digest(path):
    with path.open('rb') as f:return hashlib.file_digest(f,'sha256').hexdigest()
for name,base in [(prev/'SHA256SUMS',prev.parent),(here.parent/'mm1/SHA256SUMS',here.parent/'mm1')]:
    for ln in name.read_text().splitlines():
        h,p=ln.split('  ')
        assert digest(base/p)==h, p
a=runpy.run_path(str(here/'audit-reboots.py'))
assert digest(a['img'])==a['sha']
import os, uuid
prior=str(uuid.UUID(os.environ["SALAMI_AUDIT_ENTRY_ID"]))
seen={prior}
rows=[]
for batch,number in [(prev,5),(here,10)]:
    check=a['check']
    check.__globals__['group']=batch
    with (batch/'verified.csv').open() as f: logged=list(csv.DictReader(f))
    assert len(logged)==number
    for i in range(1,number+1):
        r=check(i,prior)
        assert r['boot'] not in seen
        assert all(str(v)==logged[i-1][k] for k,v in r.items())
        d=batch/f'run{i}'
        event=(d/'events.log').read_text()
        assert event.count('fastboot boot '+a['sha'])==1 and 'fastboot boot 0 ' in event
        before=(d/'before.log').read_text()
        if rows:
            assert 'kernel=mm-recovery-v3 notes_sha256=27ffc4426d6d835b1b5eefed88942f827b15e3239f1eb6652fc42dd916d14395' in before
        else:
            assert 'kernel=stock' in before
        gpu=(d/'gpu.log').read_text()
        start=float(re.search(r'\[\s*([\d.]+)\][^\n]*Starting salami-prepare-gpu',gpu)[1])
        end=float(re.search(r'\[\s*([\d.]+)\][^\n]*(?:Finished salami-prepare-gpu|start operation timed out)',gpu)[1])
        row=dict(index=len(rows)+1,batch=batch.name,previous=prior,**r,
                 gpu_initial_seconds=round(end-start,3),
                 shutdown_evidence='ssh' if 'Orderly Bootloader reboot acknowledged' in event else 'systemd+relay',
                 health='ok' if r['gpu']=='ready' and r['wake']=='ready' and r['encoder_messages']==0 else 'review')
        print(row['index'],r['boot'][:8],r['initial_panel_seconds'],row['gpu_initial_seconds'],r['vblank'],row['health'],row['shutdown_evidence'])
        rows.append(row)
        prior=r['boot']
        seen.add(prior)
assert len(rows)==15 and len(seen)==16
with (here/'all-15.csv').open('w',newline='') as f:
    out=csv.DictWriter(f,fieldnames=list(rows[0]))
    out.writeheader()
    out.writerows(rows)
for batch in (rows[5:],rows):
    panel=[float(r['initial_panel_seconds']) for r in batch]
    print('PASS',len(batch),'distinct reboots. Clean functional checks',sum(r['health']=='ok' for r in batch),
        'first panel init min/mean/max',min(panel),round(statistics.mean(panel),2),max(panel))
print('Final boot',prior)
