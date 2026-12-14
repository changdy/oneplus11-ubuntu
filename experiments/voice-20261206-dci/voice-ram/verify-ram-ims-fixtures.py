"""Exercise the RAM-only IMS package and its gating decisions off-device."""

from hashlib import sha256
import json
from pathlib import Path, PurePosixPath
import runpy
import subprocess
import tarfile
from types import SimpleNamespace
from unittest.mock import patch


here = Path(__file__).resolve().parent
archive = here / 'salami-ram-ims-timed-payload.tar.gz'
assert sha256(archive.read_bytes()).hexdigest() == (here / f'{archive.name}.sha256').read_text().split()[0]
with tarfile.open(archive, 'r:gz') as bundle:
    wire = {name: bundle.extractfile(name).read() for name in bundle.getnames()}
data = wire.pop('PAYLOAD-SHA256SUMS').decode()
assert data == ''.join(f'{sha256(content).hexdigest()}  {name}\n' for name, content in wire.items())
assert wire['verify-ram-voice'] == (here / 'verify-ram-voice.py').read_bytes().replace(b'\r\n', b'\n')
assert b'/run/salami-cellular-nv' in wire['ims-mobile-data-trial']
for name in ('ims-mobile-data-trial', 'ims-dial-trial'):
    assert b'/run/salami-ims-dial-payload/verify-ram-voice' in wire[name]
assert wire['install-dial-payload.sh'].index(b'sha256sum') < wire['install-dial-payload.sh'].index(b'"$source/verify-ram-voice"')

probe = runpy.run_path(str(here / 'verify-ram-voice.py'))
env = probe['verify_boot'].__globals__
trial = probe['TRIAL']
nv = probe['NV']
base = probe['BASE_BUILD']
disks = [f'sd{name}' for name in 'abcdef']
host = '/sys/devices/platform/soc/1d84000.ufshc/block'
lower = f'{host}/sda/sda14'


def fixture(*, wrong_root=False, ram_link=False, writable_lower=False, writable_disk=False,
            timer=False, wrong_modem_path=False, no_radio=False, wrong_partition=False,
            seconds=None, elapsed=100, next_usec='t 180000000'):
    contents = {f'{trial}/boot-id': 'phb110-voice-ram-20261206T001036Z\n',
                '/etc/salami-userdata-build': base + '\n',
                '/sys/firmware/devicetree/base/compatible': 'oneplus,salami\0qcom,sm8550\0',
                '/var/lib/rmtfs/.salami-mobile-ready': base + '\n',
                f'{lower}/partition': '14\n',
                f'{lower}/uevent': 'PARTNAME=userdata\n' if not wrong_partition else 'PARTNAME=misc\n',
                f'{lower}/ro': '1\n',
                '/proc/51/cmdline': ('/usr/bin/rmtfs\0-o\0' +
                                      ('/var/lib/rmtfs' if wrong_modem_path else nv) + '\0-s\0')}
    redirects = {'/sys/dev/block/8:14': lower}
    if ram_link:
        redirects[nv] = '/var/lib/rmtfs'
    for index, disk in enumerate(disks):
        contents[f'/run/luns/{index}'] = disk + '\n'
        contents[f'{host}/{disk}/ro'] = '0\n' if writable_disk and index == 1 else '1\n'
        redirects[f'/sys/class/block/{disk}'] = f'{host}/{disk}'

    class FixturePath(PurePosixPath):
        def read_text(self):
            return contents[str(self)]

        def read_bytes(self):
            return self.read_text().encode()

        def resolve(self, strict=False):
            return FixturePath(redirects.get(str(self), str(self)))

        def is_dir(self):
            return str(self) == nv

    mounts = {'/': ('ext4' if wrong_root else 'overlay',
                    f'rw,lowerdir={trial}/lower,upperdir={trial}/upper,workdir={trial}/work', '0:24'),
              '/run': ('tmpfs', 'rw', '0:23'),
              f'{trial}/lower': ('ext4', 'rw' if writable_lower else 'ro,norecovery', '8:14')}

    def command(*args):
        if args[0] == 'busctl':
            assert args[-1] == 'NextElapseUSecMonotonic'
            return next_usec
        if args[0] == 'findmnt':
            target = args[3]
            fstype, options, dev = mounts[target]
            return json.dumps({'filesystems': [dict(target=target, fstype=fstype, options=options,
                                                     **{'maj:min': dev})]})
        if args[:3] == ('systemctl', 'is-active', '--quiet'):
            assert args[3] == probe['RETURN_TIMER']
            if not timer:
                raise subprocess.CalledProcessError(3, args)
            return ''
        assert args[-1] == 'rmtfs.service'
        return '0' if no_radio else '51'

    argv = ['verify-ram-voice'] + (['--seconds', str(seconds)] if seconds is not None else [])
    with patch('sys.argv', argv), patch.dict(env, {'Path': FixturePath, 'command': command,
                          'time': SimpleNamespace(monotonic_ns=lambda: elapsed * 1_000_000_000),
                          'os': SimpleNamespace(geteuid=lambda: 0,
                                                uname=lambda: SimpleNamespace(release=probe['RELEASE']))}):
        return probe['main']()


assert fixture(timer=True) == 0
assert fixture(wrong_root=True, timer=True) == 1
assert fixture(writable_lower=True, timer=True) == 1
assert fixture(writable_disk=True, timer=True) == 1
assert fixture(wrong_partition=True, timer=True) == 1
assert fixture() == 1
assert fixture(wrong_modem_path=True, timer=True) == 1
assert fixture(ram_link=True, timer=True) == 1
assert fixture(no_radio=True, timer=True) == 1
assert fixture(timer=True, seconds=30, elapsed=130) == 0
assert fixture(timer=True, seconds=30, elapsed=131) == 1
assert fixture(timer=True, seconds=30, next_usec='t 0') == 1
assert fixture(timer=True, seconds=30, next_usec='invalid property') == 1
print('Verified archive, RAM-only runtime, read-only lower and disks, trial deadline and volatile modem NV')
