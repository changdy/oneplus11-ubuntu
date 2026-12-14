from pathlib import Path
import subprocess, sys, tempfile
root = Path('build/mm-lab-20261213')
orig = root / 'attended-F'
with tempfile.TemporaryDirectory() as tmp:
    t = Path(tmp)
    script = t / 'verify-wake-F.py'
    script.write_bytes((root / script.name).read_bytes())
    fixture = t / 'attended-F'
    fixture.mkdir()
    for name in ('history.log','before-300.log','after-300.log','idle-300.log'):
        (fixture / name).write_bytes((orig / name).read_bytes())
    def run():
        return subprocess.run([sys.executable,'-B',str(script),'300'],capture_output=True)
    assert run().returncode == 0
    for f, old, new in [
        ('after-300.log','0x600001df 0x10101 0','0x600001df 0x101 0'),
        ('after-300.log','0x40000000 0x60004001 0','0x40000000 0x40000000 0'),
        ('after-300.log','frozen=0','frozen=1'),
        ('idle-300.log','suspended_ms=376346','suspended_ms=17737'),
        ('idle-300.log','restored t=','missing t=')]:
        s=(orig/f).read_text()
        assert old in s
        (fixture/f).write_text(new.join(s.rsplit(old,1)))
        res=run()
        assert res.returncode != 0 and (b'AssertionError' in res.stderr or b'ValueError' in res.stderr)
        print('PASS rejected', f, new)
        (fixture/f).write_text(s)
