#!/usr/bin/env python3
"""Run the initramfs sampling scripts against synthetic devices in temporary directories."""
from pathlib import Path
import os
import shutil
import signal
import stat
import subprocess
import tempfile
import time


if not __debug__:
    raise SystemExit('Run without -O')

REPO = Path(__file__).resolve().parents[2]
SOURCE = REPO / 'scripts/initramfs/ssc-evidence.sh'
SAMPLING = SOURCE.with_name('ssc-sampling.sh')


def put(root, path, content, *, executable=False):
    target = root / path
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_bytes(content.encode() if isinstance(content, str) else content)
    if executable:
        target.chmod(0o700)
    return target


def check(path, *, initial='0', control='sample', compatible=True, qrtr=True, interrupt=False, manifest=True,
          initial_fault='', pulse_fault='',
          platform_id='8', subtype_id='0', platform_version='65536', platform_name='MTP', subtype_name='Unknown'):
    directory = Path(path)
    source = SOURCE.read_text()
    sampling = SAMPLING.read_text().replace('/sys/', f'{directory}/sys/')
    library = put(directory, 'sampling.sh', sampling)
    source = source.replace('/bin/salami-ssc-sampling', str(library))
    for mount in ('dev', 'opt', 'proc', 'run', 'sys'):
        source = source.replace(f'/{mount}/', f'{directory}/{mount}/')
    source = source.replace('/bin/busybox timeout', shutil.which('timeout'))
    source = source.replace('/bin/busybox sha256sum', shutil.which('sha256sum'))
    mount = put(directory, 'mount', '''#!/bin/sh
test "$#" -eq 6 && test "$4" = ro,nodev,nosuid,noexec || exit 1
mountpoint=$6
mkdir "$mountpoint/qcom_socinfo"
cp "$SSC_FIXTURE"/socdebug/* "$mountpoint/qcom_socinfo/"
''', executable=True)
    umount = put(directory, 'umount', '''#!/bin/sh
info=$1/qcom_socinfo
rm -f -- "$info/hardware_platform" "$info/hardware_platform_subtype" "$info/platform_version"
rmdir "$info"
''', executable=True)
    source = source.replace('/bin/busybox mount', str(mount)).replace('/bin/busybox umount', str(umount))
    probe = put(directory, 'probe.sh', source)
    put(directory, 'proc/device-tree/compatible', b'oneplus,salami\0qcom,sm8550\0' if compatible else b'linux,virt\0')
    put(directory, 'proc/uptime', '102.00 10.00\n')
    put(directory, 'dev/kmsg', '')
    os.mknod(directory / 'dev/fastrpc-adsp', stat.S_IFCHR | 0o600, os.makedev(1, 3))
    put(directory, 'sys/class/remoteproc/remoteproc0/name', 'cdsp\n')
    put(directory, 'sys/class/remoteproc/remoteproc0/state', 'running\n')
    put(directory, 'sys/class/remoteproc/remoteproc1/name', 'adsp\n')
    put(directory, 'sys/class/remoteproc/remoteproc1/state', 'running\n')
    put(directory, 'sys/devices/soc0/soc_id', '519\n')
    put(directory, 'sys/devices/soc0/revision', '2.0\n')
    put(directory, 'socdebug/hardware_platform', platform_id + '\n')
    put(directory, 'socdebug/hardware_platform_subtype', subtype_id + '\n')
    if platform_version is not None:
        put(directory, 'socdebug/platform_version', platform_version + '\n')
    led = put(directory, 'sys/class/leds/white:flash/brightness', initial + '\n')
    fault = put(directory, 'sys/class/leds/white:flash/flash_fault', initial_fault + '\n')
    put(directory, 'opt/salami-ssc/config/factory-fixture', '')
    if manifest:
        put(directory, 'opt/salami-ssc/config/sensors/config/json.lst', 'salami_test.json\n')
    put(directory, 'opt/salami-ssc/bin/hexagonrpcd', f'''#!/bin/sh
set -eu
test "${{7:-}}" = "$SSC_FIXTURE/run/salami-ssc"
info="$SSC_FIXTURE/run/salami-ssc/socinfo"
test "$(cat "$info/soc_id")" = 519
test "$(cat "$info/revision")" = 2.0
test "$(cat "$info/hw_platform")" = '{platform_name}'
test "$(cat "$info/platform_subtype")" = '{subtype_name}'
test "$(cat "$info/platform_subtype_id")" = '{subtype_id}'
test "$(cat "$info/platform_version")" = '{platform_version}'
touch "$SSC_FIXTURE/platform-read-ok"
exec sleep 60
''', executable=True)
    put(directory, 'opt/salami-ssc/bin/ld.so', '#!/bin/sh\nshift 2\nexec "$@"\n', executable=True)
    lookup = "printf '  400    0        0    7  123 Snapdragon Sensor Core service\\n'" if qrtr else 'exit 0'
    put(directory, 'opt/salami-ssc/bin/qrtr-lookup', f'''#!/bin/sh
for attempt in 1 2 3 4 5 6 7 8 9 10; do
    [ ! -f "$SSC_FIXTURE/platform-read-ok" ] || break
    sleep 0.05
done
{lookup}
''', executable=True)
    put(directory, 'opt/salami-ssc/bin/ssccli', f'''#!/usr/bin/env python3
from pathlib import Path
import sys
import time

if sys.argv[1] == '--sensor=accelerometer':
    print('Accelerometer sensor measurement: X=0.000000 Y=0.000000 Z=9.810000 m/s²')
    sys.exit(0)
with Path({str(directory / 'light-clients')!r}).open('a') as clients:
    clients.write('light client\\n')
print('Light sensor measurement: invalid Lux', flush=True)
time.sleep(2.6)
print('Light sensor measurement: 60.000000 Lux', flush=True)
previous = Path({str(led)!r}).read_text().strip()
while True:
    current = Path({str(led)!r}).read_text().strip()
    if current in ('0', '1') and current != previous:
        previous = current
        if current == '1' and {bool(pulse_fault)!r}:
            Path({str(fault)!r}).write_text({pulse_fault!r} + '\\n')
        if {control!r} == 'sample':
            lux = '230.000000' if current == '1' else '60.000000'
            print(f'Light sensor measurement: {{lux}} Lux', flush=True)
    time.sleep(0.05)
''', executable=True)
    (directory / 'run/evidence').mkdir(parents=True)
    with subprocess.Popen(['/bin/sh', probe], env=dict(os.environ, SSC_FIXTURE=str(directory)),
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True) as process:
        if interrupt:
            deadline = time.monotonic() + 10
            while time.monotonic() < deadline and led.read_text().strip() != '1':
                time.sleep(0.05)
            assert led.read_text().strip() == '1'
            process.send_signal(signal.SIGTERM)
        _, errors = process.communicate(timeout=20)
    assert not errors, errors
    assert (directory / 'run/evidence/ssc-complete').is_file()
    assert led.read_text().strip() == initial
    assert not (directory / 'run/salami-ssc/soc-debug/qcom_socinfo').exists(), 'debugfs was not unmounted'
    evidence = (directory / 'run/evidence/ssc.txt').read_text()
    if 'attaching sensor file service' in evidence:
        assert (directory / 'platform-read-ok').is_file(), 'startup did not receive correct SoC identity'
    clients = directory / 'light-clients'
    if clients.is_file():
        assert clients.read_text() == 'light client\n'
    return process.returncode, evidence


with tempfile.TemporaryDirectory(prefix='salami-ssc-fixture.') as work:
    code, evidence = check(Path(work) / 'sample')
    assert code == 0 and all(line in evidence for line in (
        'stock sensor configuration list SHA-256',
        'SSC platform MTP, subtype Unknown (0), version 65536',
        'QRTR service 400 registered', 'acceleration received three-axis samples',
        'torch-off-before recorded 1 lux event', 'torch-on recorded 1 lux event',
        '230.000000 Lux', 'torch returned to off', 'torch-off-after recorded 1 lux event',
    )), evidence
    assert 'invalid Lux' not in evidence
    print('Fixture: late initial lux, acceleration, one light subscription and three phases; torch restored')

    code, evidence = check(Path(work) / 'qrd', platform_id='11', subtype_id='5',
                           platform_name='QRD', subtype_name='SKUG', platform_version='131072', qrtr=False)
    assert code != 0 and 'SSC platform QRD, subtype SKUG (5), version 131072' in evidence, evidence
    assert 'QRTR service 400 did not register' in evidence, evidence
    print('Fixture: FastRPC file service gets the measured QRD subtype and version')

    for name, parameters, expected in (
        ('missing-soc-version', {'platform_version': None}, 'platform, subtype, or version was unavailable'),
        ('invalid-soc-version', {'platform_version': '0x10000'}, 'invalid hardware platform version'),
        ('unknown-platform', {'platform_id': '255'}, 'unrecognized hardware platform ID 255'),
        ('unknown-subtype', {'subtype_id': '255'}, 'unrecognized MTP subtype ID 255'),
    ):
        code, evidence = check(Path(work) / name, **parameters)
        assert code != 0 and expected in evidence and 'attaching sensor file service' not in evidence, evidence
    print('Fixture: missing, malformed and unsupported SoC fields stop before FastRPC and unmount debugfs')

    code, evidence = check(Path(work) / 'unchanged', control='quiet')
    assert code == 0 and all(line in evidence for line in (
        'torch-on returned no new lux event', 'torch returned to off', 'torch contrast incomplete',
    )), evidence
    print('Fixture: no new event is reported separately from the initial working light sample')

    code, evidence = check(Path(work) / 'initial-fault', initial_fault='controller-over-temperature')
    assert code == 0 and all(line in evidence for line in (
        'torch-off-before recorded 1 lux event', 'torch-off-before reported flash fault: controller-over-temperature',
        'torch pulse skipped due to flash fault status',
    )), evidence
    assert 'torch set to minimum' not in evidence
    print('Fixture: a pre-existing flash fault skips the pulse and preserves the initial lux evidence')

    code, evidence = check(Path(work) / 'pulse-fault', pulse_fault='controller-over-temperature')
    assert code == 0 and all(line in evidence for line in (
        'torch-off-before recorded 1 lux event', 'torch-on reported flash fault: controller-over-temperature',
        'torch returned to off', 'torch contrast invalid due to flash fault status',
    )), evidence
    assert 'torch-on recorded' not in evidence
    print('Fixture: a fault during the pulse restores brightness and invalidates the lux comparison')

    code, evidence = check(Path(work) / 'signal', interrupt=True)
    assert code != 0 and 'torch returned to off' in evidence, evidence
    print('Fixture: SIGTERM during the active torch pulse restores brightness to zero')

    code, evidence = check(Path(work) / 'active', initial='1')
    assert code == 0 and 'LED was unavailable or already active' in evidence and 'torch-off-before' not in evidence, evidence
    print('Fixture: already-active torch preserved')

    code, evidence = check(Path(work) / 'nossc', qrtr=False)
    assert code != 0 and 'service 400 did not register' in evidence, evidence
    print('Fixture: absent SSC service exits before LED access')

    code, evidence = check(Path(work) / 'missing-registry-list', manifest=False)
    assert code != 0 and 'stock sensor configuration list missing' in evidence, evidence
    assert 'attaching sensor file service' not in evidence
    print('Fixture: missing stock manifest is reported before FastRPC attachment')

    code, evidence = check(Path(work) / 'virt', compatible=False)
    assert code == 0 and 'capture skipped on non-Salami hardware' in evidence, evidence
    print('Fixture: non-Salami platform exits before ADSP access')
