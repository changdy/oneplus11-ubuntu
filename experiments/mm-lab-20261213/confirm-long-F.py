import sys,uuid,time,re,hashlib
from pathlib import Path
o=Path('build/mm-lab-20261213')
sys.path.insert(0,str(o.parent/'mm-recovery-20261213/installed-1153'))
import attended as h
d=o/'attended-F'
new=str(uuid.UUID((d/'boot-id').read_text()))
assert __debug__ and (d/'sent').exists() and (d/'boot-attempt').read_text().strip()=='395c5158a074ff128c019528861f774d0505a6ba69379d807fcfbb4e62e2ab45' and new!=(d/'original-id').read_text().strip()
with h.m.connect(timeout=6) as c:
    q=lambda cmd,timeout=14:h.p.query(c,cmd,timeout)
    assert q("cat /proc/sys/kernel/random/boot_id")==new and q("sha256sum /sys/kernel/notes").split()[0]=='40bb91da39d468706168dfb2e33a7eae4eedec4d47abec746e3756ee6dacff29'
    assert sys.argv[1:]==['--onsite-300'] and not (d/'long-confirmed').exists()
    assert (d/'idle-300-attempt').exists() and not (d/'normal-request').exists() and not (d/'STOP').exists()
    assert (d/'readback.log').read_bytes()==(d/'pre-readback.log').read_bytes()
    assert all(s in (d/'fastboot.log').read_text() for s in ('unlocked: yes','current-slot: a','slot-successful:a: yes'))
    st=h.state(c,new)
    assert st['build']==h.m.EXPECTED_BUILD and st['model']==h.m.EXPECTED_MODEL
    unit='salami-attended-mdss-'+new[:8]+'-300'
    journal=q("journalctl -b -u "+unit+".service --no-pager -o cat | grep -E '^(suspended|gated|idle|initial|restored) t='")
    print(journal)
    suspended,=[float(l.split()[1][2:]) for l in journal.splitlines() if l.startswith('suspended ')]
    assert 'restored ' not in journal and 'idle ' not in journal
    elapsed=float(q('cat /proc/uptime').split()[0])-suspended
    print('elapsed',elapsed)
    assert 260 < elapsed < 600
    trace=q("cat /sys/kernel/debug/interconnect/salami_mm_history")
    assert trace.startswith('frozen=0') and ' irq-rr 0x50030 0x60004001 0x10101 0 ' in trace
    prev=(d/'before-300.log').read_text().splitlines()[-1]
    assert prev in trace and len([v for v in trace.split(prev)[1].splitlines() if ' vote 0x50030 ' in v])==1
    (d/'long-presence.log').write_text(trace+'\n')
    probe=r"""set -eu
unit=__UNIT__
test "$(cat /proc/sys/kernel/random/boot_id)" = '__F_ID__'
test "$(systemctl is-active "$unit.service")" = active
test "$(cat /sys/class/drm/card*-DSI-1/dpms)" = Off
cd /sys/bus/platform/devices/ae00000.display-subsystem/power
test "$(cat control)" = auto
test "$(cat runtime_status)" = suspended
test "$(findmnt -n -o FSTYPE -T "/run/$unit")" = tmpfs
test "$(stat -c '%u:%a' "/run/$unit")" = 0:700
test ! -L "/run/$unit"
test ! -e "/run/$unit/confirmed"
mkdir -m 700 "/run/$unit/confirmed"
echo gate-ready""".replace('__F_ID__',new).replace('__UNIT__',unit)
    with (d/'long-confirmed').open('x') as fd:print(new,elapsed,file=fd)
    print(q(probe))
    h.log(d,'owner present for 300s wake, transient gate confirmed at suspended seconds',round(elapsed,2))
