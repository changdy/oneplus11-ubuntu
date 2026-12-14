from pathlib import Path
import uuid, re, hashlib
if not __debug__:
    raise RuntimeError('Assertions must be enabled')
d=Path("build/mm-lab-20261213/attended-G")
def get(k):return (d/k).read_text(errors="replace")
ids=[str(uuid.UUID(get(n).strip())) for n in ("original-id","boot-id","recovered-id")]
assert len(set(ids))==3
assert get('entry').strip()==ids[0] and get('normal-request').strip()==ids[1]
events=get('events.log')
assert events.count('one temporary G boot')==1 and events.count('fastboot boot return 0')==1 and events.count('ordinary restart request 0')==1 and 'PASS normal installed kernel' in events
with (d.parent/'G/boot.img').open('rb') as f:
    assert get('boot-attempt').strip()==hashlib.file_digest(f,'sha256').hexdigest()=='b5a658f22561aee88df814841b1513f5ba2a57dc63ba86f7debd3b25103ba3f0'
checks=get('pre-readback.log').splitlines()
assert len(checks)==16 and checks==get('readback.log').splitlines() and len(set(checks))==16
for i,f in enumerate(('final-preflight.log','postcheck.log','installed.log')):
    s=get(f)
    assert all(c in s.splitlines() for c in checks) and ids[i] in s
    assert 'readonly_ufs_probe=65536 bytes' in s and "'failed_units': []" in s and "'dstate_threads': []" in s
    print('PASS',f,ids[i][:8],'16 digests, UFS read, no failed units or D-state threads')
assert 'on\nactive' in get('installed.log') and 'PASS MDSS held' in get('postcheck.log')
assert 'PASS installed and runtime Iris files' in get('postcheck.log')
assert get("history.log").startswith("frozen=0")
for i,k in enumerate(('retest','return'),start=1):
    samples=get(k+"-display.log").splitlines()
    assert all(row.split()[1]==ids[i][:8] for row in samples)
    on=[r for r in samples if 'dpms=On enabled=enabled' in r and 'class=greeter greetd=active phoc=1 phrog=1' in r and re.search('light=[1-9]',r)]
    off=[r for r in samples if 'dpms=Off' in r]
    assert on
    print(k,len(samples),'samples, first On',on[0],'last On',on[-1][:27],'first Off',off[0][:27] if off else '-')
relay=get('relay.log')
blocks=re.split(r'^# verified boot ([a-f0-9-]{36})\s*$',relay,flags=re.M)
print('relay', [b[:8] for b in blocks[1::2]])
for b in ids[1:]:
    s=''.join(v for k,v in zip(blocks[1::2],blocks[2::2]) if k==b)
    assert 'display-on command sent' in s
    assert 'Salami MM boot floor released' in get('postcheck.log' if b==ids[1] else 'installed.log')
    errors=re.findall('^.*(?:Salami MM stall:|Error sending AMC|WARNING: drivers/soc/qcom/rpmh|EXT4-fs error|I/O error, dev|blocked for more|ufs.*abort|DPU resume blocked|MDSS resume blocked|Kernel panic|vblank wait timed out|no encoder).*$',s,flags=re.I|re.M)
    print(b[:8],'boot log',len(s),'bytes, signatures',len(errors))
    for er in errors[:5]:print(er[:180])
    assert not errors
rows=[line.split() for line in get('history.log').splitlines()[2:]]
assert len(rows)==193 and all(len(r)==9 for r in rows)
cn=[r for r in rows if r[3].startswith("cn1-")]
assert len(cn)==13 and all(r[3]=='cn1-result' and r[4]=='0x50020' and r[7]=='0' for r in cn)
release,=[r for r in rows if r[3]=="release"]
assert release[5]=='0x2' and release[7]=='0'
mm=[r for r in rows if r[3:5]==['vote','0x50030']]
before=[r for r in mm if r[5]=='0x40000000']
assert len(before)==3 and all(r[6]=='0x60004001' and int(r[0])<int(release[0]) for r in before)
after=[r for r in mm if int(r[0])>int(release[0])]
assert len(after)==3 and all(r[5:7]==['0x600001df','0x600001df'] for r in after)
for r in after:
    assert rows[rows.index(r)+1][3:8]==['irq-rr','0x50030','0x600001df','0x10101','0']
assert not any(r[6]=='0x40000000' for r in mm)
print('PASS CN1 batches and three post-release MM0 votes. No complete MM0 withdrawal in this run.')
print("PASS G boot and recovery evidence")
