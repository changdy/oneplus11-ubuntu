import re, pathlib
root=pathlib.Path('build')
target=root/'regression-20261212/feature-audit'
pre=re.compile(rb'(?:cmd=\d+ .*?addr=0x0*5003[04].*?(?:msgid=0x10108|rr=1).*?status=0x101\b|(?:WARNING:|WARNING: CPU:).*?(?:rpmh_write_batch|rpmh.c:).*?v4l_id|Error\(-110\).*?addr=0x0*5003[04]\b)',re.I)
maxsize=40*1024*1024
out=[]
count=0
for d in sorted(root.iterdir()):
    if not d.is_dir() or not re.search('202612(?:0[5-9]|10)',d.name):continue
    for f in d.rglob('*'):
        if f.suffix.lower() not in ('.log','.txt','.tsv','.jsonl','.kmsg') or not f.is_file() or f.stat().st_size>maxsize:continue
        count+=1
        for n,line in enumerate(f.read_bytes().splitlines(),1):
            if len(line)>4000:continue
            m=pre.search(line)
            if m:out.append(f'{f.as_posix()}\t{n}\t{m[0].decode(errors="replace")}')
print("pre-11 files",count,"matching lines",len(out))
for group in ('50030','50034','v4l_id'):
 a=[x for x in out if group in x]
 print(group,len(a),*a[:4],sep='\n')
(target/'pre-11.tsv').write_bytes(('\n'.join(out)+'\n').encode())
p=root/'coordination-20261211'
dirs=[root/'antigravity-monitor-20261210/persistent-boot',p/'nat-field-artifacts',p/'voice-ram-poweroff-artifacts',p/'voice-ims-ram-artifacts',root/'rpmh-boot-pack-20261212/mm-pair-d-artifacts']
relevant='NF_TABLES NF_NAT NF_CONNTRACK IP_NF_NAT NFT_MASQ BRIDGE_NETFILTER QCOM_Q6V5_PAS QCOM_FASTRPC KVM VIDEO_QCOM_IRIS DRM_MSM'.split()
rows=[]
for d in dirs:
    if not (d/'kernel.config').exists():print('missing',d);continue
    cfg=dict(re.findall(r'(?m)^CONFIG_(\w+)=(.*)$',(d/'kernel.config').read_text()))
    rows.append(d.name+'\t'+'\t'.join(cfg.get(k,'-') for k in relevant))
t='artifact\t'+'\t'.join(relevant)+'\n'+'\n'.join(rows)
print(t)
(target/'kernel-matrix.tsv').write_bytes((t+'\n').encode())
