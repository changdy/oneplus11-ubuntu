import uuid,re,hashlib
from pathlib import Path
d=Path('build/mm-lab-20261213/attended-F')
def read(f):return (d/f).read_text().strip()
ids=[str(uuid.UUID(read(f))) for f in ['original-id','boot-id','recovered-id']]
assert len(set(ids))==3
relay=read('relay.log')
assert re.findall(r'^# verified boot ([a-f0-9-]+)$',relay,re.M)==ids[:2]
recovery=read('relay-return.log')
assert re.findall(r'^# verified boot ([a-f0-9-]+)$',recovery,re.M)==ids[1:]
trial=relay.split('# verified boot '+ids[1])[1]
assert not re.search('Salami MM stall:|Error sending AMC|resume blocked|Failed to set bandwidth|blocked for more|EXT4-fs error|I/O error, dev|Kernel panic',recovery,re.I)
assert not re.search('Salami MM stall:|Error sending AMC|resume blocked|Failed to set bandwidth|blocked for more|EXT4-fs error|I/O error, dev|Kernel panic',trial,re.I)
assert read('pre-readback.log')==read('readback.log')
installed=read('installed.log')
before=read('pre-readback.log').splitlines()
assert len(before)==16 and all(r in installed.splitlines() for r in before)
assert 'PASS running kernel' in installed and 'readonly_ufs_probe=65536 bytes' in installed
assert "'failed_units': []" in installed and "'dstate_threads': []" in installed
assert 'on\nactive' in installed and '6' in read('recovered-hold.log').splitlines()
assert read('events.log').count('one temporary F boot')==1 and read('events.log').count('ordinary restart request')==1
print('PASS F normal restart, distinct boots, 16 readbacks, installed pair, UFS direct read, MDSS held')
print('trial panel cmds',trial.count('display-on command sent'),'encoder errors',trial.count('no encoder found'))
print('boots',*(v[:8] for v in ids))
