"""Compare actual D and E transitions on PHB110. No device access."""
from pathlib import Path
import re,uuid
root=Path(__file__).resolve().parent
if not __debug__:raise RuntimeError("Keep assertions enabled")
def read(f):return f.read_text().strip()
def history(path):
    header,cols,*rows=read(path).splitlines()
    assert cols=='ns pid origin event addr a b ret published_ns'
    assert len(rows)==int(header.split('count=')[1])
    data=[]
    for row in rows:
        ns,pid,source,op,addr,a,b,rc,stamp=row.split()
        data.append((int(ns),source,op,int(addr,0),int(a,0),int(b,0),int(rc),int(stamp)))
    assert all(a[0]<=b[0] for a,b in zip(data,data[1:]))
    return data
def analyze(label):
    folder=root/('attended-'+label)
    inp=history(folder/'before-idle.log')
    trace=history(folder/'after-idle.log')
    assert trace[:len(inp)]==inp
    after=trace[len(inp):]
    release,=[t for t in inp if t[2]=='release']
    assert release[4:7]==(2,1,0) and release[0]>120*10**9 and any(t[2]=='dsi-frame' and t[0]<release[0] for t in inp)
    assert not any(t[2]=='vote' and t[3]==0x50030 and t[4]==0x40000000 and t[0]>release[0] for t in inp)
    log=read(folder/'idle.log')
    initial=int(re.search(r'^initial .*?control=on status=active suspended_ms=(\d+)',log,re.M)[1])
    idle=int(re.search(r'^idle .*?panel=Off .*?control=auto status=suspended suspended_ms=(\d+)',log,re.M)[1])
    assert idle-initial>=2000
    zero=next(r for r in after if r[2]=='vote' and r[3]==0x50030 and r[4]==0x40000000)
    apply=next(r for r in after if r[0]>zero[0] and r[2]=='vote' and r[3]==0x50030 and r[4]&(1<<29))
    assert zero[1]==apply[1]=='mdss'
    assert zero[5]==(0x60004001 if label=='E' else 0x40000000)
    zack,=[r for r in after if zero[0]<r[0]<apply[0] and r[2:6]==('irq-rr',0x50030,zero[5],0x10101)]
    assert zero[0]<=zack[7]<=zack[0]
    print(f'{label} suspended_ms_delta={idle-initial} MM0 idle={zero[5]:#x} reply_in_us={(zack[0]-zack[7])/1000:.3f} gap_to_wake_s={(apply[0]-zack[0])/1e9:.6f}')
    response=next(r for r in after if r[0]>apply[0] and r[2]=='result' and r[4]&1)
    ack=[r for r in after if apply[0]<r[0]<response[0] and r[2:6]==('irq-rr',0x50030,apply[5],0x10101)]
    print(f'{label} wake={apply[4]:#x} actual={apply[5]:#x} ret={response[6]} ACK={len(ack)} submission_to_result_ms={(response[0]-apply[0])/1e6:.3f}')
    if label=='D':assert response[6]==-110 and not ack
    if label=='E':
        assert any(r[2]=='idle-begin' and r[0]<=zero[0] for r in after)
        if ack:
            print(f'E hardware ACK status=0x10101 elapsed_us={(ack[0][0]-ack[0][7])/1000:.3f}')
    return apply[4:6]
assert analyze('D')==analyze('E')

folder=root/'attended-E'
trace=history(folder/'after-history.log')
assert read(folder/'after-history.log').startswith('frozen=0')
assert not any(r[6]<0 for r in trace)
begin,=[r for r in trace if r[2]=='idle-begin']
end,=[r for r in trace if r[2]=='idle-end']
assert begin[3:5]==(0x50030,10) and end[3:7]==(0x50030,0,0x600001df,0)
assert 2*10**9 < end[0]-begin[0] < 10*10**9
floor,=[r for r in trace if r[2]=='vote' and r[0]>=begin[0] and r[4]!=r[5]]
assert floor[3:6]==(0x50030,0x40000000,0x60004001)
assert len([r for r in trace if r[2]=='vote' and r[3]==0x50034 and r[0]>begin[0]])==0
higher,=[r for r in trace if r[2:5]==('irq-rr',0x30080,4) and r[0]>begin[0]]
assert higher[7]>end[0]
print('E MMCX 4 published %.3f ms AFTER acknowledged resume result' % ((higher[7]-end[0])/1e6))
log=read(folder/'idle.log')
assert 'PASS once' in log
t=[int(re.search(r'^'+s+r' .*?suspended_ms=(\d+)',log,re.M)[1]) for s in ('initial','idle','awake','restored')]
assert t[-1]==t[-2] and t[1]>t[0]
print('E final MDSS suspended counter delta:',t[-1]-t[0],'ms')
health=read(folder/'final-E-health.log')
assert 'readonly_ufs_probe=65536 bytes' in health and 'runtime_status=active' in health and 'control=on' in health
assert float(health.split()[0])>end[0]/1e9+10
ids=[str(uuid.UUID(read(folder/f))) for f in ['original-id','boot-id','recovered-id']]
assert len(set(ids))==3
relay=read(folder/'relay.log')
assert re.findall(r'^# verified boot ([a-f0-9-]+)$',relay,re.M)==ids
trial=relay.split('# verified boot '+ids[1])[1].split('# verified boot '+ids[2])[0]
assert trial.count('display-on command sent')==2
assert not re.search('Salami MM stall:|Error sending AMC|resume blocked|Failed to set bandwidth|blocked for more|EXT4-fs error|I/O error, dev|Kernel panic',trial)
assert (folder/'pre-readback.log').read_bytes()==(folder/'readback.log').read_bytes()
installed=read(folder/'installed.log')
before=read(folder/'pre-readback.log').splitlines()
assert len(before)==16 and all(r in installed.splitlines() for r in before)
assert 'PASS running kernel' in installed and 'readonly_ufs_probe=65536 bytes' in installed
assert "'failed_units': []" in installed and "'dstate_threads': []" in installed
assert 'on\nactive' in installed and '6' in read(folder/'recovered-hold.log').splitlines()
print("PASS E normal restart, distinct boots, 16 readbacks, installed pair, UFS direct read, MDSS held")
