"""Audit the saved Windows-side evidence. Does not contact a phone."""
from pathlib import Path
from collections import Counter
import datetime, hashlib, json, math, statistics as stats, sys, uuid, re
assert __debug__
d=Path(__file__).resolve().parent
a=d.parent/'attended-G'
expected=(a/'pre-readback.log').read_text().splitlines()
bid=str(uuid.UUID((a/'recovered-id').read_text().strip()))
assert len(expected)==len(set(expected))==16
def table(name):
    file=d/(name+'.jsonl')
    return [json.loads(row) for row in file.read_text().splitlines() if row.strip()] if file.exists() else []
def span(v):
    v=sorted(v)
    return [v[0],round(stats.median(v),3),v[math.ceil(.95*len(v))-1],v[-1]]
def dist(rows,key,scale=1):return span([round(float(r[key])/scale,3) for r in rows])
def ts(t):return datetime.datetime.fromtimestamp(t,datetime.timezone(datetime.timedelta(hours=8))).strftime('%H:%M:%S')
full='--complete' in sys.argv
assert not (d/'STOP').exists() and not table('usb')
interrupt,=table('alerts')
assert interrupt['why']=='cycle 38 RuntimeError' and (d/'STOP-before-cycle-38').exists()
rechecks=table('retry-preflight')
assert len(rechecks)==2 and all(all(x[k] for k in ['same','free','ready','empty']) for x in rechecks)
probe,=table('resume-probe')
assert probe['panel']=='Off' and probe['oncmd']=='38'
assert interrupt['epoch']<rechecks[0]['epoch']<rechecks[1]['epoch']<probe['epoch']
print('One preflight pause before 38, observed counters unchanged, rechecked twice')
mon=float((d/'monitor-start').read_text())
hh,steps,edges,cc,gg,ii,qq=map(table,('health','steps','edge','cycles','groups','icc','qemu-summary'))
assert [r['n'] for r in hh]==list(range(len(hh)))
assert [r['n'] for r in cc]==list(range(1,len(cc)+1))
assert [r['n'] for r in gg]==list(range(10,10*len(gg)+1,10))
assert [r['n'] for r in qq]==list(range(1,len(qq)+1))
assert not table('icc-missed')
stage=sorted(hh+steps+edges+[probe],key=lambda r:r['epoch'])
assert all(float(x['up'])<float(y['up']) for x,y in zip(hh,hh[1:]))
assert all(r['ctrl']=='on' and r['pm']=='active' and r['suspend']=='241' and r['errors']=='0'
           and r['state']=='running' and r['class']=='greeter' and r['phoc']==r['phrog']=='1'
           and r['render']=='yes' and int(r['temp'])<400 and int(r['charge'])>40 for r in stage)
files=['before-installed.log','pause-check.log']+[f"group-{r['n']}.log" for r in gg]
if full:files.append('after-installed.log')
for f in files:
    s=(d/f).read_text()
    assert bid in s and all(t in s.splitlines() for t in expected)
    assert 'readonly_ufs_probe=65536 bytes' in s and 'PASS COS15 831' in s
    assert "'failed_units': []" in s and "'dstate_threads': []" in s
    assert 'PASS running kernel, command line, loaded modules and mount state agree' in s
print('clock',ts(mon),ts(hh[-1]['epoch']),round(hh[-1]['epoch']-mon,2),'s; edge',ts(edges[0]['epoch']),ts(edges[-1]['epoch']))
print('boot',bid[:8],'samples',len(hh),'all observations',len(stage),'full checks',len(files))
print('min, median, p95, max')
print('cadence s',span([round(y['epoch']-x['epoch'],2) for x,y in zip(hh,hh[1:])]),'USB query ms',dist(hh,'latency_ms'))
print('battery deg C',dist(stage,'temp',10),'charge %',dist(stage,'charge'),'MemAvailable MiB',dist(stage,'mem',1024),'procs_blocked',dict(Counter(r['blocked'] for r in stage)))
gaps=[]
for r in cc:
    n=r['n']
    before,on,after,result=[json.loads(row) for row in (d/f'cycle-{n:02d}.log').read_text().splitlines() if row]
    assert r['stage']=='result' and r['storage_reads']==2 and all(r[k]==v for k,v in result.items())
    assert r['start']==before['up'] and r['on']==on['up'] and r['end']==after['up']
    assert r['start']<r['on']<r['end'] and r['on']-r['start']>=r['hold']-.01
    for row,s in [(before,'before'),(after,'after')]:
        assert row['stage']==s and row['panel']=='Off' and row['link']=='disabled' and row['active']==0 and row['mode']=='i 3'
    assert on['stage']=='on' and on['panel']=='On' and on['link']=='enabled' and on['active']==1 and on['mode']=='i 0' and on['light']>0
    assert after['suspend']==on['suspend']==before['suspend']==241
    for key in ['kms','dsi']:
        assert on[key]-before[key]==r[key]>0
    for step,idx in [('before',n),('after',n+1)]:
        sample,=[x for x in steps if x['n']==n and x['stage']==step]
        assert int(sample['init'])==int(sample['oncmd'])==idx and sample['panel']=='Off' and sample['enabled']=='disabled'
    if n>1:
        gap=round(r['start']-cc[n-2]['end'],2)
        assert gap>0
        gaps.append((gap,n))
print('cycles',len(cc),'longest off intervals (s, next cycle)',sorted(gaps,reverse=True)[:5])
for field in ['ms_on','ms_off','kms','dsi','hold']:print(field,dist(cc,field))
print('groups first/last, span, max dpms on ms, max temp C')
for g in gg:
    sub=cc[g['n']-10:g['n']]
    print(sub[0]['n'],sub[-1]['n'],ts(sub[0]['epoch']),ts(sub[-1]['epoch']),dist(sub,'ms_on')[-1],dist(sub,'temp',10)[-1])
early,=[r for r in ii if r['n']==38 and r['epoch']<interrupt['epoch']]
assert early['phase']=='pre' and early['panel']==early['end']=='Off'
ii=[r for r in ii if r!=early]
patterns=Counter()
for row in ii:
    lit=row['phase']=='lit'
    assert row['panel']==row['end']==('On' if lit else 'Off')
    a1=row['nodes']['qns_mem_noc_hf']
    c1=row['nodes']['qhs_display_cfg']
    assert a1==row['nodes']['qnm_mdp']
    patterns[(row['panel'],a1['avg'],a1['peak'],c1['avg'],c1['peak'])]+=1
    assert c1['paths']==[[3,0,57000]] and c1['peak']==57000
    val=([7,3919104,800000] if lit else [7,0,0])
    assert sorted(a1['paths'])==sorted([val,[7,0,400000]])
    assert (a1['avg'],a1['peak'])==((3919104,800000) if lit else (0,400000))
print('ICC pattern',dict(patterns))
print('CPU peaks',dict(Counter(r['nodes']['chm_apps']['peak'] for r in ii)))
print('guest runs',len(qq),'configuration pairs',len({(r['cpu'],r['mem']) for r in qq}))
assert all(r['passed'] and r['sha']==(a/'boot-attempt').read_text().strip() for r in qq)
if full:
    assert len(hh)==241 and hh[-1]['epoch']-mon>=3600
    assert len(steps)==120 and len(cc)==60 and len(gg)==6 and len(qq)==11
    assert cc[36]['epoch']<early['epoch']<interrupt['epoch']<probe['epoch']<steps[74]['epoch']
    assert cc[37]['n']==steps[74]['n']==38 and steps[74]['oncmd']=='38'
    assert len(edges)==2 and edges[-1]['phase']=='after' and edges[-1]['panel']=='Off'
    assert edges[-1]['epoch']-edges[0]['epoch']>3600 and float(edges[-1]['up'])-float(edges[0]['up'])>3600
    assert edges[-1]['init']==edges[-1]['oncmd']=='61'
    assert len(ii)==75 and len(set(row['n'] for row in ii))==25
    for n in set(row['n'] for row in ii):
        a0,b0,c0=[row for row in ii if row['n']==n]
        assert [r['phase'] for r in (a0,b0,c0)]==['pre','lit','post']
        trial=cc[n-1]
        assert a0['finish']<trial['start']<b0['start']<=b0['finish']<trial['on']<trial['end']<c0['start']
    print('PASS completed device and model audit')
else:
    print('PASS partial audit')
