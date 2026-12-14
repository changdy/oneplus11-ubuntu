#!/usr/bin/env python3
"""Compare two temporary F boots and the ordinary return from each one."""
from pathlib import Path
import argparse
import hashlib
import re
import uuid
if not __debug__:
    raise RuntimeError("enable assertions")
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('evidence', type=Path, help='directory containing F, attended-F and attended-F2')
o = parser.parse_args().evidence
first=o/'attended-F'
repeat=o/'attended-F2'
def read(path):
    return path.read_text().strip()
def kernel_time(s,pattern):
    return float(re.search(r'^\[\s*(\d+\.\d+)\].*'+pattern,s,re.M)[1])
def session(d,log,post):
    data=read(d/log)
    return data.split('# verified boot '+post)[1].split('# verified boot ')[0]
ids=[read(first/n) for n in ['original-id','boot-id','recovered-id']]+[read(repeat/n) for n in ['boot-id','recovered-id']]
assert len(set(map(uuid.UUID,ids)))==5
assert ids[2]==read(repeat/'original-id')
sha=hashlib.sha256((o/'F/boot.img').read_bytes()).hexdigest()
assert sha==read(first/'boot-attempt')==read(repeat/'boot-attempt')=='395c5158a074ff128c019528861f774d0505a6ba69379d807fcfbb4e62e2ab45'
checks=read(first/'pre-readback.log')
assert len(checks.splitlines())==16
for d in (first,repeat):
    report=read(d/'installed.log')
    assert all(l in report.splitlines() for l in checks.splitlines())
    assert read(d/'recovered-id') in report and 'PASS running kernel' in report
    assert 'readonly_ufs_probe=65536 bytes' in report and "'failed_units': []" in report
    assert "'dstate_threads': []" in report and 'on\nactive' in report
    assert read(d/'events.log').count('ordinary restart request 0')==1
    assert read(d/'events.log').count('one temporary F boot')==1
    assert 'PASS normal installed kernel' in read(d/'events.log')
assert all(read(d/n)==checks for d in (first,repeat) for n in ('readback.log','pre-readback.log'))
for i,(name,d,relay,log,watch) in enumerate((
    ('F1',first,'relay.log','greeter-timing.log',None),
    ('baseline',first,'relay-return.log','return-greeter-timing.log','return-display.log'),
    ('F2',repeat,'relay.log','greeter-timing.log','retest-display.log'),
    ('final-return',repeat,'relay-return.log','return-greeter-timing.log','return-display.log')),1):
    trace=session(d,relay,ids[i])
    stamps=read(d/log)
    on=kernel_time(stamps,'display-on command sent')
    greet=kernel_time(stamps,'Started greetd.service')
    opened=kernel_time(stamps,'session opened')
    assert on<greet<opened
    assert not re.search('Salami MM stall:|Error sending AMC|resume blocked|blocked for more|EXT4-fs error|I/O error, dev|Kernel panic',trace,re.I)
    print(name,f'panel={on} greetd={greet} greeter_open={opened} encoder_errors={trace.count("no encoder found")}')
    if name in ('F1','F2'):
        hist=read(d/'history.log')
        frame=int(re.search(r'^(\d+) \d+ \w+ dsi-frame ',hist,re.M)[1])/1e9
        ready=int(re.search(r'^(\d+) \d+ \w+ runtime-ready ',hist,re.M)[1])/1e9
        assert hist.startswith('frozen=0') and frame<opened<ready and ready>=120
        assert 'PASS installed and runtime Iris files' in read(d/'postcheck.log')
        print(f'  frame={frame:.6f}s, {(opened-frame)*1000:.3f}ms before greeter session open, runtime-ready={ready:.6f}s')
    if watch:
        rows=read(d/watch).splitlines()
        assert all(ids[i][:8] in line and 'control=on pm=active' in line for line in rows)
        up=lambda l:float(re.search(r'up=([0-9.]+)',l)[1])
        visible=[r for r in rows if 'dpms=On enabled=enabled' in r and 'class=greeter greetd=active phoc=1 phrog=1' in r]
        off=[r for r in rows if 'dpms=Off enabled=disabled' in r]
        print(f'  sample On from {up(visible[0])} to {up(visible[-1])}, first Off {up(off[0]) if off else "not sampled"}')
print('PASS same F boot image, 16 protected areas match across all checks, distinct boots')
