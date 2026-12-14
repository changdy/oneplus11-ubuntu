#!/usr/bin/env python3
"""Cross-check trace chronology, identity, isolation and actual measurement scope. Run in repo."""
import csv, hashlib, re
from pathlib import Path
from collections import Counter
if not __debug__:
    raise RuntimeError('Checks required')
repo=Path.cwd()
build=repo/'build'
old=build/'regression-20261212'
packs=build/'rpmh-boot-pack-20261212'
c,d,i=[packs/f'mm-pair-{label}-artifacts' for label in ('c','d','d-iris4')]
u=build/'mm-recovery-20261213/mm1'
def rd(file):
    return file.read_text(errors='replace',encoding='utf-8-sig')
def sha(file):
    return hashlib.sha256(file.read_bytes()).hexdigest()
def diff(a,b):
    def chunks(root):
        txt=rd(root/'candidate-full-source.patch').split('diff --git ')[1:]
        blocks={s.split()[0][2:]:s for s in txt}
        assert len(blocks)==len(txt)
        return blocks
    x,y=chunks(a),chunks(b)
    return sorted(p for p in x.keys()|y.keys() if x.get(p)!=y.get(p))
for file in ['salami.dtb','module-pair.sha256','Module.symvers']:
    assert len({sha(root/file) for root in (c,d,i,u)})==1
    print('C/D/D-Iris4/current identical',file,sha(c/file))
assert sha(c/'userdata-root.sh')==sha(d/'userdata-root.sh')!=sha(u/'userdata-root.sh')
assert sha(d/'candidate-full-source.patch')==sha(u/'candidate-full-source.patch')
assert sha(d/'kernel.config')==sha(u/'kernel.config')
switch=' icc_bcm_voter.salami_mm_boot_floor=1'
assert rd(d/'kernel.config').count(switch)==1 and rd(d/'kernel.config').replace(switch,'')==rd(c/'kernel.config')
assert diff(c,d)==['drivers/interconnect/qcom/bcm-voter.c']
assert diff(d,i)==['drivers/interconnect/core.c']
print('C->D only kernel patch delta',diff(c,d),'config adds'+switch,'userdata-root.sh identical')
print('D->current same config and kernel patch, userdata-root.sh changed; D->D-Iris4 kernel patch delta',diff(d,i))
print('Current boot image',sha(u/'boot-userdata.img'))
f=old/'mm-pair-c-live'
raw=rd(f/'relay-collect.log')
a=raw.split('# verified boot 03e30120-')[1].split('# verified boot ')[0]
k={int(n):(int(t)/1e6,m) for n,t,m in re.findall(r'^\d+,(\d+),(\d+),[^;\n]*;(.*)$',a,re.M)}
assert 'mdss_runtime_resume+' in a
sample,publish=map(int,re.search(r'MM boot deadline sample_ns=(\d+) publish_ns=(\d+).*guarded_addr=0x50030',a).groups())
z=[int(t) for t in re.findall(r'prior-ack addr=0x5003[04] publish_ns=\d+ irq_ns=(\d+) data=0x40000000 rr=1 status=0x10101',a)]
assert len(z)==2 and z[0]<z[1]<publish
print('C verified boot 03e30120, unique kmsg records in collection',len(k))
print('Zero ACK interval (us)',(z[1]-z[0])/1e3,'MM0/MM1 zero ACK to request (ms)',[(publish-t)/1e6 for t in z])
print('Request to diagnostic sample (s)',(sample-publish)/1e9)
req=re.findall(r'MM boot requested cmd=(\d+) addr=(0x\w+) data=(0x\w+) rr=(\d)',a)
regs=re.findall(r'MM boot registers cmd=(\d+) addr=(0x\w+) data=(0x\w+) msgid=\w+ status=(0x\w+)',a)
assert len(req)==len(regs)==5 and [x[:3] for x in req]==[x[:3] for x in regs]
missing=[r[1] for r,t in zip(req,regs) if r[-1]=='1' and not int(t[-1],16)&0x10000]
assert missing==['0x50030']
print('Missing among requested responses:',missing)
fail=sorted((t,m) for t,m in k.values() if '-110' in m)
cpus=[m for t,m in fail if m.startswith('cpu cpu')]
for mark in ['Salami MM stall:', 'Error sending AMC RPMH requests']:
    count=sum(mark in m for _,m in k.values())
    assert count==1
    print(mark,count)
print('Captured -110 lines',len(fail),'from',fail[0][0],'to',fail[-1][0],'CPU lines',len(cpus),f'({100*len(cpus)/len(fail):.2f}%)')
print(Counter(s.split(': ',1)[1] for s in cpus).most_common(4))
assert fail[0][0]>sample/1e9
check=rd(f/'second-check.log')
assert all(s in check for s in ['boot=03e30120-','uptime=160','ssh.service=active','readonly_ufs_probe=65536','DSI version probe resume failed: -16'])
print('C at 160 s: SSH active, UFS 65536 B, DSI resume error -16')
mods=re.findall('^loaded .+$',check,re.M)
assert len(mods)==2
for suffix,num in [('', 'a747a1dc'),('2','bcf8c956')]:
    t=rd(old/f'mm-pair-d-live{suffix}/first.log')
    assert all(s in t for s in ['boot='+num,'kernel=mm-pair-d ','Class=greeter','card1-DSI-1/enabled=enabled','PASS running kernel',*mods])
    print('D',num,'same loaded driver IDs; DSI enabled, greeter; no claim of visible pixels')
print('D live3 excluded: no verified new boot result')
di=old/'mm-pair-d-iris4-live'
for name,values in [('release',['zero mask=0x2','runtime_active_time 0','iris_irqs=0']),('post-login',['runtime_active_time 1653','iris_irqs=1','wake_complete=1'])]:
    t=rd(di/(name+'.log'))
    assert all(s in t for s in ['boot=ee260f52-',*mods,*values])
    print('D-Iris4 ee260f52',name,values)
assert 'Class=user' in rd(di/'session-change.log')
csvpath=Path(__file__).resolve().parent.parent/'phb110-boot-review-20261213/boot-checks.csv'
rows=list(csv.DictReader(rd(csvpath).splitlines()))
assert len({row['boot_id_prefix'] for row in rows})==len(rows)==19
for row in rows:
    root=repo/row['log_folder_in_repo']
    t=rd(root/'after.log')+rd(root/'hardware.log')
    assert all(s in t for s in [row['boot_id_prefix'],'zero mask=0x2',*mods])
    assert all(s not in t for s in ['Salami MM stall:', 'MM boot deadline sample_ns=', 'zero vote failed', 'Error sending AMC RPMH'])
    assert row['mdss_screen_off']=='active' and row['iris_active_ms']==row['iris_irqs']=='0'
print('Current 19 archived after+hardware checks: same driver IDs, mask 2, none of 4 stall/error signatures in these excerpts.')
print('No binary claim of equivalence across root filesystems. An excerpt cannot exclude unlogged errors.')
