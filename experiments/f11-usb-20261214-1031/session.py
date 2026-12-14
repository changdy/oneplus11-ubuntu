from pathlib import Path
import sys,uuid,hashlib,re,json,time,runpy
o=Path('build/mm-lab-20261213')
prev=o/'reboot-2122'
head=runpy.run_path(str(prev/'once.py'))
h=head['h']
m,p,fb=h.m,h.p,h.fb
last=(prev/'recovered-id').read_text().strip()
installed=head['notes']
normal_checks=(prev/'pre-readback.log').read_text().splitlines()
assert __debug__ and len(normal_checks)==16 and 'PASS normal installed kernel' in (prev/'events.log').read_text()

import subprocess, shlex
o=o.resolve()
first=o/'night-f1'
lab=o/'night-f1-1'
current=(first/'r3/boot-id').read_text()
F=runpy.run_path(str(o/'attend-F2-once.py'))
fn=F['notes']
source=Path('scripts/phb110-mdss-idle.py').read_text()
PANEL=(prev/'view.py').read_text().split('probe=r"""')[1].split('"""')[0]
def check():
    F['check']()
    assert hashlib.sha256(source.encode()).hexdigest()=='c046d3790c320882939d4bcf2e4b0c973c24193ac699f8464f1a3c1c8bc613a5'
    assert (lab/'qemu.log').read_text().count('write map checked')==4 and F['expect'] in (lab/'qemu.log').read_text()
    assert 'PASS 256 simulated' in (lab/'functional.log').read_text() and (lab/'replay.log').read_text().strip().endswith('OK')
    assert 'Testing F' in (lab/'commit.log').read_text()
    assert not (lab/'STOP').exists()
check()

prior=(o.parent/'mm-lab-20261214/series-P2/return')
last=(prior/'passed').read_text().strip()
assert last==(prior/'boot-id').read_text().strip() and last.startswith('40c88d6d-')
original_f=F
lab=Path("build/f11-usb-20261214-1031").resolve()
fn="6e8c5b38cf0d8e0afc3ef6204c067dd0a9fd45e10798720636e9043ce4bcf08c"
F=dict(original_f,img=lab/"boot.img",notes=fn,expect="f4f42a3ec18c5a41f7bfad634749f4fd45a4bc35b90457eff9a8d89e45893560")
source=(lab/"phb110-mdss-idle.py").read_text()
new_checks=[s.replace(h.sha,F["expect"]) for s in normal_checks]
assert len(new_checks)==16 and sum(a!=b for a,b in zip(normal_checks,new_checks))==1
def check():
    assert __debug__ and not (lab/"STOP").exists()
    original_f["check"]()
    assert fb.sha256_file(F["img"])==F["expect"] and F["img"].stat().st_size==201326592
    assert fb.sha256_file(lab/"kernel.notes")==fn
    assert fb.sha256_file(lab/"phb110-mdss-idle.py")=="05030796e3c5becf13492ddf7f8da47485a61046a0d0f282ee7e2dd7a7784274"
    assert source==Path("scripts/phb110-mdss-idle.py").read_text().replace(original_f["notes"],fn)
    assert fb.sha256_file(lab/"handoff")=="74a6c3ac85fd908c11fdc7a52d2e052f86ed801bd5a2e0abaefc8a1a744f70ca"
    assert fb.sha256_file(lab/"usb.patch")=="502c286097965298e460b7e9d8006ef2e0f91a53c73918cd4a149d4e7f06fc69"
    for log in ["qemu.log","qemu-release.log"]:
        rows=(lab/log).read_text()
        assert rows.count("write map checked")==4 and F["expect"] in rows
    assert "PASS UDC timeout" in (lab/"usb-release.log").read_text()
    assert "PASS 256 simulated" in (lab/"functional.log").read_text()
    assert "PASS both parent timeouts" in (lab/"commit.log").read_text()
    assert (lab/"series.log").read_text().strip().endswith("OK")
    assert (lab/"mock.log").read_text().count("PASS mock")==5
    assert (lab/"policy-test.log").read_text().strip().endswith("OK")
check()
def identity(c,bid,sha):
    live=p.query(c,'cat /proc/sys/kernel/random/boot_id; sha256sum /sys/kernel/notes').split()
    assert live[0]==bid and live[1]==sha
    st=h.state(c,bid)
    assert st['gpu_render']=='yes' and st['Class']=='greeter'
    assert p.query(c,r"""set -eu
test "$(busctl --system get-property org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager RebootParameter)" = 's ""'
test "$(ss -Hnt state established '( sport = :22 )' |wc -l)" = 1
test "$(loginctl list-sessions --no-legend |awk '{print $1}' | while read -r i;do loginctl show-session "$i" -p Remote --value;done|grep -c ^yes$ || :)" = 1
test "$(blockdev --getro /dev/sde)" = 1
test "$(cat /sys/bus/platform/devices/ae00000.display-subsystem/power/control)" = on
test "$(cat /sys/bus/platform/devices/ae00000.display-subsystem/power/runtime_status)" = active
test "$(systemctl is-enabled salami-mdss-hold.service)" = enabled
test "$(systemctl is-active graphical.target)" = active
test "$(systemctl is-active greetd)" = active
test "$(pgrep -xc phoc)" = 1 && test "$(pgrep -xc phrog)" = 1 || exit 2
echo OK""")=='OK'
    return {k:st[k] for k in ('uptime','Class','calls','gpu_render','failed_units','dstate_threads')}

def audit(c,d,stage):
    dm=p.query(c,'dmesg --notime --level=emerg,alert,crit,err')
    (d/(stage+'-errors.log')).write_text(dm+'\n')
    filt=r'Salami MM stall:|resume blocked|Error sending AMC|EXT4-fs error|I/O error, dev|blocked for more|ufs.*abort|WARNING:|Kernel panic|vblank wait timed out|no encoder|\bOops:|watchdog: BUG|soft lockup|hard LOCKUP|Call trace:|flip_done timed out|ring .*hang|synchronous external abort|rcu: .*stall|timed out waiting for.*(vblank|CRTC)|internal error:|BUG:|mm0.*timeout|dsi.*timeout'
    alerts=p.query(c,"dmesg |grep -Ei "+shlex.quote(filt)+" || echo clear")
    (d/(stage+'-alerts.log')).write_text(alerts+'\n')
    assert alerts=='clear','critical kernel alert: '+alerts[:150]
    if stage=='baseline':return
    baseline=(lab/'baseline-errors.log').read_text().strip().splitlines()
    def normalize(line):
        return re.sub(r'remoteproc\d+: request_firmware', 'remoteproc: request_firmware',line.strip())
    known={normalize(row) for row in baseline}
    new=[line for line in dm.splitlines() if normalize(line) not in known]
    if new:
        ident=p.query(c,'cat /proc/sys/kernel/random/boot_id')
        reviewed=lab/('verified-boot-'+ident)
        if reviewed.exists() and reviewed.read_text().splitlines()==new:
            h.log(d,'previously reviewed exact delta for this boot',stage,ident[:8],len(new))
            (d/(stage+'-reviewed.log')).write_text(reviewed.read_text())
            return
        (d/(stage+'-delta.log')).write_text('\n'.join(new)+'\n')
        h.log(d,'hold for review before PM:',len(new),'startup differences',new[0][:92])
        raise RuntimeError('check startup differences')
def baseline():
    if not (lab/'installed.log').exists():
        report=h.inspect(True)
        assert all(line in report.splitlines() for line in normal_checks)
        assert last in report and 'PASS COS15 831' in report and 'Salami MM boot floor released' in report
        with m.connect(timeout=6) as c:
            print(identity(c,last,installed))
            audit(c,lab,'baseline')
        (lab/'installed.log').write_text(report)
        h.log(lab,'PHB110 22811 COS15.831 root, boot_a, 16 digests, idle OK',last[:8])
    else: assert last in (lab/'installed.log').read_text()
def verified(bid):
    return (lab/'relay.log').is_file() and ('# verified boot '+bid) in (lab/'relay.log').read_text(errors='replace')
def launch_relay():
    assert not (lab/'relay.log').exists()
    collector,lf=m.start_relay_collector(fb.RELAY_SCRIPT,fb.RELAY_KEY,m.HOST,m.SOURCE,lab/'relay.log',lab/'collector.log',seconds=2240)
    lf.close()
    (lab/'collector.pid').write_text(str(collector.pid))
    for i in range(36):
        assert collector.poll() is None
        if verified(last):return collector
        time.sleep(.5)
    raise RuntimeError('no live relay')

def start(d,bid,normal=False):
    check()
    pre=installed if bid==last else fn
    d.mkdir()
    (d/'original-id').write_text(bid)
    previous=(lab/'installed.log').read_text()
    if normal and (lab/'installed-new').is_file():
        assert (lab/'installed-new').read_text().strip()==bid
        previous=previous.replace(h.sha,F['expect'])
    (d/'final-preflight.log').write_text(previous)
    (d/'pre-readback.log').write_text('\n'.join(new_checks if normal and (lab/'installed-new').is_file() else normal_checks)+'\n')
    with m.connect(timeout=6) as c:
        st=identity(c,bid,pre)
        h.log(d,'before reboot',bid[:8],st)
        assert verified(bid) and not (lab/'STOP').exists()
        if normal:
            assert pre==fn
            if (lab/'installed-new').is_file():
                status=(lab/'deploy.log').read_text()
                assert 'VERIFIED boot_a='+F['expect'] in status and 'readonly=yes' in status
            assert p.query(c,'timeout -k 3 12 sync && echo synced',20)=='synced'
            (d/'normal-request').write_text(bid)
            rc,out,err=m.run_ssh(c,"systemctl --no-block --no-ask-password reboot",sudo=True,timeout=10)
            assert rc in (0,-1)
            h.log(d,'normal return to installed kernel',rc)
            return
        audit(c,d,'prev')
        check()
        with (d/'entry').open('x') as fd:print(bid,file=fd)
        h.log(d,'orderly reboot to bootloader')
        rc,out,err=m.run_ssh(c,"sh -s <<'ENDENTRY'\n"+F['entry'].read_text()+"\nENDENTRY",sudo=True,timeout=69)
        h.log(d,'entry',rc,out.strip())
        assert rc in (-1,0) and 'Reboot parameter on logind: s "bootloader"' in out
    fb.wait_for_fastboot(timeout=90)
    with (d/'fastboot.log').open('x') as logf:
        fb.verify_fastboot_vars(logf)
        check()
        with (d/'boot-attempt').open('x') as fd:print(F['expect'],file=fd)
        h.log(d,'paired kalama non-userspace unlocked successful A bootable, temp F1.1 + USB',F['expect'][:12])
        rc,msg=fb.run_fastboot(['boot',str(F['img'])],timeout=80)
        logf.write(msg)
        h.log(d,'fastboot boot',rc,msg.strip())
        assert rc==0 and msg.count('OKAY')>=2
    (d/'sent').write_text(str(time.time()))

def watch(d,normal=False,permanent=False):
    old=(d/'original-id').read_text()
    target=installed if normal and not permanent else fn
    assert (d/('normal-request' if normal else 'sent')).exists()
    until=time.monotonic()+378
    log=d/'display.log'
    threshold=0
    while time.monotonic()<until:
        try:
            with m.connect(timeout=4) as c:
                while time.monotonic()<until:
                    try:line=p.query(c,PANEL,10)
                    except RuntimeError as exc:
                        if normal and 'Remote exit -1' in str(exc) and not (d/'boot-id').exists():break
                        raise
                    new,ns,status=line.splitlines()
                    if new==old:break
                    assert str(uuid.UUID(new))==new and ns.split()[0]==target
                    if not (d/'boot-id').exists():(d/'boot-id').write_text(new)
                    assert (d/'boot-id').read_text()==new
                    up=float(status.split()[0].split('=')[1])
                    with log.open('a') as fp:print(time.strftime('%H:%M:%S'),new[:8],status,file=fp,flush=True)
                    if up>=threshold or up>=182:
                        h.log(d,new[:8],status)
                        tr=p.query(c,'cat /sys/kernel/debug/interconnect/salami_mm_history || echo missing')
                        (d/f'trace-{int(up)}.log').write_text(tr+'\n')
                        threshold=up+28
                    if up>=182:
                        identity(c,new,target)
                        assert verified(new)
                        lines=log.read_text().splitlines()
                        assert any(re.search(r'dpms=On enabled=enabled light=[1-9]\d* control=on pm=active class=greeter greetd=active phoc=1 phrog=1',l) for l in lines)
                        assert 'control=on pm=active' in lines[-1]
                        audit(c,d,'boot')
                        return new
                    time.sleep(5)
        except (OSError,EOFError,m.paramiko.SSHException):pass
        time.sleep(4)
    raise TimeoutError('fresh USB boot not confirmed')
def post(d,permanent=False):
    check()
    script=o/'postcheck-F.py'
    helper=script.read_text().replace("d=z/'attended-F'","d=Path("+repr(str(d))+")")
    assert "d=z/'attended-F'" not in helper
    assert helper.count(original_f['notes'])==1
    helper=helper.replace(original_f['notes'],fn)
    if permanent:
        helper=helper.replace("'boot_a:49152='+h.sha","'boot_a:49152='+"+repr(F['expect'])).replace("boot_a cf08fba5","boot_a f4f42a3e")
    import contextlib
    with (d/'inspect.txt').open('w') as f,contextlib.redirect_stdout(f):
        exec(compile(helper,str(script),'exec'),{'__file__':str(script),'__name__':'f1_check'})
    report=(d/'postcheck.log').read_text()
    for item in ('PASS MDSS held, no stall signatures','PASS installed and runtime Iris files','PASS COS15 831 boot_a','readonly_ufs_probe=65536 bytes','PASS module hashes and Iris v3'):
        assert item in report,item
    assert (d/'readback.log').read_text().splitlines()==(new_checks if permanent else normal_checks)
    h.log(d,'PASS F image, drivers, UFS, all 16 digest checks, held and ready')
def exercise(d,permanent=False):
    check()
    bid=(d/'boot-id').read_text().strip()
    if permanent:
        assert (d/'normal-request').exists() and not (d/'sent').exists()
    else:
        assert (d/'sent').exists() and (d/'boot-attempt').read_text().strip()==F['expect']
    assert not (d/'unit-started').exists()
    assert (d/'readback.log').read_text().splitlines()==(new_checks if permanent else normal_checks)
    assert 'PASS installed and runtime Iris files' in (d/'postcheck.log').read_text() and verified(bid)
    unit='salami-f1-1-'+bid[:8]
    with m.connect(timeout=6) as c:
        st=identity(c,bid,fn)
        audit(c,d,'before')
        _,ns,status=p.query(c,PANEL).splitlines()
        h.log(d,'pre-idle',status)
        assert ns.split()[0]==fn and 'dpms=Off enabled=disabled' in status
        raw=p.query(c,'cat /sys/kernel/debug/interconnect/salami_mm_history')
        (d/'before.log').write_text(raw+'\n')
        assert ' runtime-ready ' in raw and raw.startswith('frozen=0') and ' idle-begin ' not in raw
        assert p.query(c,"timeout -k 3 12 sync && echo synced",20)=='synced'
        assert not (lab/'STOP').exists()
        with (d/'unit-started').open('x') as fp:print(unit,file=fp)
        if permanent:
            assert p.query(c,'sha256sum /usr/local/sbin/phb110-mdss-idle.py').split()[0]==fb.sha256_file(lab/"phb110-mdss-idle.py")
        cmd='systemd-run --quiet --collect --wait --service-type=exec --expand-environment=no -p RuntimeMaxSec=65s --unit='+unit+' /usr/bin/python3 -B -u -c '+shlex.quote(source)+' '+bid+' --test-wake'
        rc,out,err=m.run_ssh(c,cmd,sudo=True,timeout=80)
        journal=p.query(c,"journalctl -b -u "+unit+".service --no-pager -o cat |grep -v -F 'python3 -B -u -c '")
        (d/'unit.log').write_text(journal+'\n')
        h.log(d,'F1 unit',rc,out[:80],err[:120],'\n'.join(l for l in journal.splitlines() if 'MM0 t=' in l or 'PASS ' in l or 'Error:' in l)[-420:])
        hist=p.query(c,'cat /sys/kernel/debug/interconnect/salami_mm_history')
        (d/'after.log').write_text(hist+'\n')
        assert rc==0 and 'PASS F1.1 suspended_ms=' in journal and journal.count('MM0 t=')==2 and hist.startswith('frozen=0')
        assert '0x40000000->0x60004001' in journal and '0x600001df->0x600001df' in journal
        time.sleep(7)
        final=identity(c,bid,fn)
        audit(c,d,'after')
        health=p.query(c,PANEL)+'\n'+p.query(c,p.rec.STORAGE,16)+'\n'+str(final)
        assert 'readonly_ufs_probe=65536 bytes' in health
        (d/'health.log').write_text(health+'\n')
        h.log(d,'post-wake UFS read OK',final)
    assert verified(bid)
    (d/'passed').write_text(bid)
    h.log(lab,d.name,'PASS',bid[:8],next(l for l in journal.splitlines() if 'PASS F1' in l))
