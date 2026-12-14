from pathlib import Path
from collections import Counter,defaultdict
import re,csv,hashlib,json
out=Path(__file__).resolve().parent
reg=out.parent
build=reg.parent
ag=build/'antigravity-monitor-20261210'
def rows(p):return list(csv.DictReader(p.open(encoding="utf-8-sig"),delimiter='\t'))
def emit(name,data):
    with (out/name).open('w',newline='',encoding='utf-8') as handle:
        w=csv.DictWriter(handle,fieldnames=list(data[0]),delimiter='\t',lineterminator='\n')
        w.writeheader()
        w.writerows(data)
timing=rows(reg/'timing/timeline.tsv')
files={build / item['warning_source'].partition('#')[0] for item in timing if item['outcome']!='display-on'}
files.update([ag/'round3-soak/relay-collect.log',reg/'mm-pair-c-live/relay-collect.log',reg/'watch-d-2h/kernel.log'])
events=defaultdict(dict)
for path in sorted(files):
    key=None
    for n,line in enumerate(path.read_text(encoding='utf-8',errors='replace').splitlines(),1):
        if line.startswith('# verified boot '):
            key=line.split()[-1]
            continue
        m=re.fullmatch(r'\d+,(\d+),(\d+),[^;]*;(.*)',line)
        if key and m:
            entry=(int(m[2])/1e6,m[3],str(path.relative_to(build).as_posix())+'#L'+str(n))
            prev=events[key].setdefault(int(m[1]),entry)
            assert prev[0:2]==entry[0:2]
focus=['4322c82a','1b9bcd37']+[k['boot'][:8] for k in timing if k['outcome']!='display-on']+['03e30120','5097ac19','795136ef','a747a1dc','bcf8c956','c089661a','65ef495a']
units={u['boot'][:8]:u for u in rows(out/'units.tsv')}
facts=[]
for short in focus:
    boot,=[b for b in events if b.startswith(short)]
    stream=[entry for _,entry in sorted(events[boot].items())]
    def first(expr):
        return next((e for e in stream if re.search(expr,e[1])),None)
    warn=first(r'WARNING: drivers/soc/qcom/rpmh.c:.*rpmh_write_batch')
    result=first(r'cmd=3 addr=0x5003[04] .*msgid=0x10108 status=0x101\b')
    on=first('display-on command sent')
    call=next((e for e in stream if warn and warn[0]<=e[0]<warn[0]+0.05 and re.search(r'(?:mdss_runtime_resume|iris_set_icc_bw)\+',e[1])),None)
    path=('MM0' if '50030' in result[1] else 'MM1') if result else '-'
    caller=re.search(r'CPU#\d+: (.*?)/\d+$',warn[1])[1] if warn else '-'
    if path=='MM1': assert caller=='v4l_id'
    assert warn or on,short
    def stamp(e):return f'{e[0]:.6f}' if e else '-'
    def unit(name):return units.get(short,{}).get(name,'-').split('/')[0]
    facts.append(dict(boot=short,slot_missing=path,warning_s=stamp(warn),caller=caller,first_stack=call[1].strip() if call else '-',on_s=stamp(on),
        smmu_faults=sum('Unhandled context fault' in e[1] for e in stream),
        docker_socket_s=unit('docker.socket'),containerd_event_s=unit('containerd.service'),docker_event_s=unit('docker.service'),
        warning=(warn or on)[2],stack=call[2] if call else '-',slot=result[2] if result else '-'))
emit('cases.tsv',facts)
print('boot, slot, warning_s, caller, path, display_on_s, SMMU faults')
for f in facts:print(*list(f.values())[:7])
print(Counter(f['slot_missing'] for f in facts))
h=[]
for d in [ag/f'soak-hardened-r{n}' for n in range(1,4)]+[ag/f'soak5h-r{n}' for n in range(1,5)]:
    summary=json.loads((d/'summary.json').read_text(encoding='utf-8-sig'))
    m=summary['metrics']
    log=(d/'startup-kernel.log').read_text(encoding='utf-8',errors='replace')
    h.append(dict(label=d.name,boot=m['new_boot'][:8],usb_s=m['usb_up_s'],ssh_s=m['ssh_ready_wall_s'],
        smmu=summary['counts']['smmu_context_faults'],tcs=summary['counts']['tcs_wait_exceeded'],
        rpmh=len(re.findall('Error sending AMC|rpmh_write_batch|TCS wait exceeded',log)),display_cmd=log.count('display-on command sent')))
emit('antigravity.tsv',h)
print('AG',len(h),'reboots, rpmh errors',sum(v['rpmh'] for v in h))
cfgs={}
for d in [ag/'persistent-boot',*(build/'coordination-20261211'/n for n in ('nat-field-artifacts','voice-ram-poweroff-artifacts','voice-ims-ram-artifacts')),build/'rpmh-boot-pack-20261212/mm-pair-d-artifacts',build/'rpmh-boot-pack-20261212/mm-pair-d-nocontainer-artifacts']:
    cfgs[d.name]=dict(re.findall(r'^CONFIG_(\w+)=(.*)$',(d/'kernel.config').read_text(),re.M))
keys=set.union(*(set(c) for c in cfgs.values()))
delta=[dict(key=k,**{name:v.get(k,'-') for name,v in cfgs.items()}) for k in sorted(keys) if len({v.get(k) for v in cfgs.values()})>1 or k in ('SM_DISPCC_8550','SM_GPUCC_8550','KVM','VIDEO_QCOM_IRIS','DRM_MSM','QCOM_FASTRPC')]
emit('kernel-delta.tsv',delta)
base=cfgs['persistent-boot']
changes=[{k for k in keys if a.get(k)!=base.get(k)}-{'LOCALVERSION','INITRAMFS_SOURCE','CMDLINE'} for a in list(cfgs.values())[1:]]
assert changes[0]==changes[1]==changes[2] and len(changes[0])==25 and all(k.startswith(('NF_','NFT_','NETFILTER_')) for k in changes[0])
assert not changes[3] and not changes[4]
print('PASS three field kernels share the same 25 changes to netfilter config. No such changes in D or D control.')
