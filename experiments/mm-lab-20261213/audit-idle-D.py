"""Cross-check the observed D wake failure with the WQHD120 boot, relay and recovery."""
from pathlib import Path
import re, uuid, hashlib
if not __debug__: raise RuntimeError("Checks required")
d=Path(__file__).resolve().parent/'attended-D'
def read(p):return (d/p).read_text()
old,bad,restored=[str(uuid.UUID(read(s).strip())) for s in ('original-id','boot-id','recovered-id')]
assert len(set((old,bad,restored)))==3
relay=read('relay.log').split('# verified boot '+bad+'\n')[1].split('# verified boot '+restored+'\n')[0]
assert relay.count('Salami MM stall:')==1
assert relay.count('Error sending AMC RPMH requests (-110)')==1
assert 'MDSS resume blocked, clocks off (-110)' in relay and 'DPU resume blocked before commit (-16)' in relay
lines=read('after-idle.log').strip().splitlines()
assert lines[0]=='frozen=1 count=177' and len(lines)==179
assert read('before-idle.log').strip().splitlines()[1:]==lines[1:170]
assert 'panel=Off link=disabled control=on status=active' in read('idle.log')
assert 'control=auto status=suspended' in read('idle.log')
assert 'control=on status=suspended' in read('idle.log')
records=[]
for row in lines[2:]:
    ns,pid,source,event,addr,x,y,ret,stamp=row.split()
    records.append((int(ns),source,event,int(addr,0),int(x,0),int(y,0),int(ret),int(stamp)))
assert all(a[0]<=b[0] for a,b in zip(records,records[1:]))
release,=[ns for ns,_,event,_,a,b,rc,_ in records if event=='release' and a==2 and b==1 and rc==0]
zero,=[ns for ns,source,event,addr,a,b,*_ in records if ns>release and event=='vote' and source=='mdss' and addr==0x50030 and a==b==0x40000000]
assert not [r for r in records if r[0]>zero and r[3]==0x30080 and r[4]>1]
vote,=[r for r in records if r[0]>zero and r[2]=='vote']
assert vote[1:6]==('mdss','vote',0x50030,0x600001df,0x600001df)
assert not any(r[2].startswith('irq-') for r in records if r[0]>vote[0])
assert records[-1][2]=='result' and records[-1][6]==-110
sample,publish=map(int,re.search(r'MM boot deadline sample_ns=(\d+) publish_ns=(\d+).*?comm=phoc',relay).groups())
assert vote[0]<=publish<sample<=records[-1][0]
prev,ack=map(int,re.search(r'prior-ack addr=0x50030 publish_ns=(\d+) irq_ns=(\d+) data=0x40000000 rr=1 status=0x10101',relay).groups())
assert zero<=prev<ack<publish
assert any(r[2:6]==('irq-rr',0x50030,0x40000000,0x10101) and r[-1]==prev for r in records)
req=re.findall(r'MM boot requested cmd=(\d+) addr=(\w+) data=(\w+) rr=(\d)',relay)
regs=re.findall(r'MM boot registers cmd=(\d+) addr=(\w+) data=(\w+) msgid=\w+ status=(\w+)',relay)
assert len(req)==len(regs)==5
for a,b in zip(req,regs):assert a[:3]==b[:3]
assert [r[1] for r,s in zip(req,regs) if r[-1]=='1' and not int(s[3],0)&(1<<16)]==['0x50030']
print('MM0 zero ACK delay %.3f us, idle to re-request %.6f s, no completion at %.6f s' % ((ack-prev)/1e3,(publish-ack)/1e9,(sample-publish)/1e9))
print('Of 5 commands, 4 requested completion; only MM0 lacks its required bit.')
print('One recorded MM stall; %d CPU bandwidth[0] errors after it.' % len(re.findall(r'cpu cpu\d+: Failed to set bandwidth\[0\]: -110',relay.split('Salami MM stall:')[1])))
assert read('pre-readback.log')==read('readback.log')
assert len(read('readback.log').splitlines())==16 and all(row in read('installed.log').splitlines() for row in read('readback.log').splitlines())
assert 'PASS running kernel' in read('installed.log') and 'readonly_ufs_probe=65536 bytes' in read('installed.log') and 'failed_units\': []' in read('installed.log')
assert 'Result=success' in read('recovery-gpu-final.log') and 'running' in read('recovery-gpu-final.log')
print('PASS all 16 readbacks, installed driver pair, Iris v3, storage probe, service recovery')
