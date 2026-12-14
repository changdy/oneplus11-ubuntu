"""Read boot-by-boot independent log records and verify the chain and tabulated results."""
import hashlib, os, re, sys, uuid
from pathlib import Path
if not __debug__:
    raise RuntimeError("enable assertions")
# Keep log replay independent of the field controller and SSH libraries.
d = Path(__file__).resolve().parent.parent
group = d / "attended-1056"
img = d / "mm1/boot-userdata.img"
sha = "cf08fba56d73bfd83775a9b5024257a1fdabde0c12818faf3844eca1898d2071"
EXPECTED_GETVARS = {
    "product": "kalama", "is-userspace": "no", "unlocked": "yes",
    "current-slot": "a", "slot-unbootable:a": "no", "slot-successful:a": "yes",
}
import csv
def check(n,prev):
    dst=group/f'run{n}'
    def get(name):return (dst/name).read_text(errors='replace')
    old=get("entry").strip()
    boot=str(uuid.UUID(get('boot-id').strip()))
    assert old==prev and boot!=prev and get('passed').strip()==boot
    f=get('fastboot.log')
    assert all(k+': '+v in f.splitlines() for k,v in EXPECTED_GETVARS.items())
    assert f.count('OKAY')==2 and "Sending 'boot.img'" in f and 'Booting' in f and 'FAILED' not in f
    e=get('events.log')
    assert 'fastboot boot '+sha in e and 'Filesystem sync completed' in e
    assert 'Reboot parameter on logind: s "bootloader"' in e
    if 'Orderly Bootloader reboot acknowledged' not in e:
        # logind may have torn down SSH before the remote shell's final echo.
        # Require the prior boot's own systemd journal and signed-off USB stream.
        assert 'entry -1 ' in e
        evidence=get('shutdown-evidence.log')
        assert evidence.splitlines()[0]==old
        assert 'Reached target shutdown.target' in evidence
        assert 'Finished systemd-reboot.service' in evidence
        assert 'Reached target reboot.target' in evidence
        shutdown=get('relay.log').split('# verified boot '+boot)[0]
        assert '# verified boot '+old in shutdown and 'systemd-shutdown[1]: Syncing filesystems and block devices.' in shutdown
        print('Confirmed orderly reboot via previous journal and paired USB log for',old)
    assert old in get('before.log') and 'PASS functional checks '+boot in e
    stream=get('relay.log')
    ids=re.findall(r'# verified boot ([\da-f-]+)',stream)
    assert ids[0]==old and ids[-1]==boot and set(ids)=={boot,old}
    k=stream.split('# verified boot '+boot,1)[-1]
    report=get('after.log')
    hw=get('hardware.log')
    assert 'boot='+boot in report and 'kernel=mm-recovery-v3 notes_sha256=27ffc4426d6d835b1b5eefed88942f827b15e3239f1eb6652fc42dd916d14395' in report
    assert 'PASS COS15 831' in report and "readonly_ufs_probe=65536 bytes" in report
    assert 'loaded msm bbda602bf2c83ac7fa671e0fb73bb048d856bb47' in report and 'loaded qcom_iris f0c1abadf105880c86b6f8813c4bc38fd5aefa31' in report
    assert 'IRIS active-ms=0\n' in report and 'iris_irqs=0\n' in hw and report.count("SALAMI_IRIS_IDENTIFIED=")==2
    assert "failed_units': []" in report and "dstate_threads': []" in report and "Class': 'greeter'" in report
    assert 'graphical.target=active' in hw and 'boot='+boot in hw
    assert 'Matched qcom-iris-decoder' in hw and 'Matched qcom-iris-encoder' in hw
    assert 'GStreamer greeter processes using filter 0 ' not in hw and 'wireplumber pid=' in hw
    assert not re.search(r'Salami MM stall:|Error sending AMC|blocked for more|Failed to set bw:|I/O error, dev|EXT4-fs error|WARNING: drivers/soc/qcom/rpmh|Kernel panic|\bOops:',k+'\n'+hw,re.I)
    for addr in ['0x50030','0x50034']:
        assert re.search('MM boot first-ack addr='+addr+r'.+rr=1 status=0x10101',hw)
    rel=re.search(r'\[\s*([\d.]+)\].*Salami MM boot floor released, zero mask=(\S+)',report)
    assert rel and float(rel[1])>=120 and rel[2]=='0x2'
    assert hw.count('Salami trial: UFS')>=4
    w=dict(line.split('=',1) for line in get('wake.log').splitlines() if '=' in line)
    assert w['wake_complete']=='1' and w['restored']==w['initial'] and w['fault_after']==w['fault_before']=='0'
    assert w['on_link']=='enabled' and w['off_link']=='disabled' and w['on_mdss']==w['off_mdss']=='active'
    assert int(w['dsi_after'])>int(w['dsi_before']) and '1440x3216": 120 ' in w['on_mode']
    a,b=map(int,w['vblank_sequences'].split(','))
    assert b>a
    gpu=get('gpu.log')
    assert 'Phoc has /dev/dri/render' in gpu and 'after. GPU ready.' in gpu
    delayed='GPU_TIMEOUT_RECHECK' in gpu
    if delayed:assert 'Failed with result' in gpu and 'Finished salami-prepare-gpu.service' in gpu
    end=int(re.findall(r' USB '+boot+r' up (\d+) greeter active .*floor released 1 errors 0',e)[-1])
    assert end>=180
    firstpanel=re.search(r'\[\s*([\d.]+)\].*WQHD120 initialization complete',report)[1]
    return dict(round=n,boot=boot,initial_panel_seconds=firstpanel,release_seconds=rel[1],vblank=f'{a}-{b}',gpu='timeout_rechecked' if delayed else 'ready',wake='passed_on_retest' if (dst/'wake-first-error.txt').exists() else 'ready',encoder_messages=len(re.findall(r'no encoder found for crtc',hw)),last_check_seconds=end)
if __name__=='__main__':
    with img.open("rb") as stream:
        assert hashlib.file_digest(stream, "sha256").hexdigest()==sha
    total=int(sys.argv[1])
    prev=str(uuid.UUID(os.environ["SALAMI_AUDIT_ENTRY_ID"]))
    records=[]
    for i in range(1,total+1):
        x=check(i,prev)
        records.append(x)
        print(x)
        prev=x['boot']
    assert len(set(x['boot'] for x in records))==total
    with (group/'verified.csv').open('w',newline='') as f:
        out=csv.DictWriter(f,fieldnames=list(records[0]))
        out.writeheader()
        out.writerows(records)
    print('PASS chain of',len(records),'distinct attended temporary boots')
