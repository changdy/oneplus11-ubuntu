#!/usr/bin/env python3
"""Verify the temporary Salami voice boot before staging an IMS trial."""

import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time


RELEASE = '7.3.5-salami-phosh-adsp-voice'
BASE_BUILD = 'phb110-ubuntu-userdata-20261205T050700Z'
TRIAL = '/run/salami-voice-ram'
RETURN_TIMER = 'salami-voice-ram-return.timer'
NV = '/run/salami-cellular-nv'


def command(*arguments):
    return subprocess.check_output(arguments, text=True, timeout=10).strip()


def mount_at(path):
    found = json.loads(command('findmnt', '--json', '--mountpoint', path,
                               '--output', 'TARGET,FSTYPE,OPTIONS,MAJ:MIN'))['filesystems']
    if len(found) != 1 or found[0]['target'] != path:
        raise RuntimeError(f'Expected one mount at {path}')
    return found[0]


def verify_boot():
    if os.geteuid() != 0 or os.uname().release != RELEASE:
        raise RuntimeError('The matching Salami RAM voice boot is required')
    stamp = Path(f'{TRIAL}/boot-id').read_text().strip()
    if not re.fullmatch(r'phb110-voice-ram-\d{8}T\d{6}Z', stamp):
        raise RuntimeError('The temporary voice boot marker is absent or invalid')
    if Path('/etc/salami-userdata-build').read_text().strip() != BASE_BUILD:
        raise RuntimeError('Installed Ubuntu build differs from the trial baseline')

    root = mount_at('/')
    volatile = mount_at('/run')
    lower = mount_at(f'{TRIAL}/lower')
    root_options = set(root['options'].split(','))
    expected = {f'lowerdir={TRIAL}/lower', f'upperdir={TRIAL}/upper', f'workdir={TRIAL}/work'}
    if root['fstype'] != 'overlay' or not expected.issubset(root_options) or volatile['fstype'] != 'tmpfs':
        raise RuntimeError('The trial root must use the verified tmpfs overlay paths')
    if lower['fstype'] != 'ext4' or 'ro' not in lower['options'].split(','):
        raise RuntimeError('The installed Ubuntu mount must be read-only')
    verify_internal(lower)
    command('systemctl', 'is-active', '--quiet', RETURN_TIMER)


def verify_internal(lower):
    dt = Path('/sys/firmware/devicetree/base/compatible').read_bytes().split(b'\0')
    if not {b'oneplus,salami', b'qcom,sm8550'}.issubset(dt):
        raise RuntimeError('The Salami device tree is required')
    volume = (Path('/sys/dev/block') / lower['maj:min']).resolve(strict=True)
    luns = [Path(f'/run/luns/{index}').read_text().strip() for index in range(6)]
    if len(set(luns)) != 6 or volume.parent.name != luns[0]:
        raise RuntimeError('The lower mount does not belong to the protected UFS inventory')
    if (volume / 'partition').read_text().strip() != '14' or 'PARTNAME=userdata' not in (volume / 'uevent').read_text().splitlines():
        raise RuntimeError('The mounted partition is not the verified Ubuntu userdata partition')
    for name in luns:
        if not re.fullmatch(r'sd[a-z]+', name):
            raise RuntimeError('Invalid internal disk name')
        disk = (Path('/sys/class/block') / name).resolve(strict=True)
        if '1d84000.ufshc' not in disk.parts or (disk / 'ro').read_text().strip() != '1':
            raise RuntimeError(f'Internal disk {name} is outside the expected UFS host or is writable')
    if (volume / 'ro').read_text().strip() != '1':
        raise RuntimeError('The lower block partition is writable')


def verify_radio():
    pid = int(command('systemctl', 'show', '--property=MainPID', '--value', 'rmtfs.service'))
    if pid < 1:
        raise RuntimeError('rmtfs is inactive')
    argv = Path(f'/proc/{pid}/cmdline').read_bytes().strip(b'\0').split(b'\0')
    if argv != [b'/usr/bin/rmtfs', b'-o', NV.encode(), b'-s']:
        raise RuntimeError('rmtfs is using an unexpected NV path')
    if Path(NV).resolve(strict=True) != Path(NV) or not Path(NV).is_dir():
        raise RuntimeError('The volatile NV path must be a real directory')
    if Path('/var/lib/rmtfs/.salami-mobile-ready').read_text().strip() != BASE_BUILD:
        raise RuntimeError('The installed cellular baseline did not validate')


def verify_trial_window(seconds):
    timer_path = '/org/freedesktop/systemd1/unit/salami_2dvoice_2dram_2dreturn_2etimer'
    reply = command('busctl', '--system', 'get-property', 'org.freedesktop.systemd1', timer_path,
                    'org.freedesktop.systemd1.Timer', 'NextElapseUSecMonotonic')
    value = re.fullmatch(r't ([0-9]+)', reply)
    if value is None or int(value[1]) == 0:
        raise RuntimeError('The trial reboot deadline is unavailable')
    # Allow the independent settings or service restore to finish before reboot begins.
    remaining = (int(value[1]) - time.monotonic_ns() // 1000) / 1_000_000
    if remaining < seconds + 20:
        raise RuntimeError(f'Trial needs {seconds + 20}s before reboot; {max(0, remaining):.0f}s remain')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--seconds', type=int, help='Trial duration to fit before the reboot deadline')
    args = parser.parse_args()
    try:
        verify_boot()
        verify_radio()
        if args.seconds is not None:
            verify_trial_window(args.seconds)
    except (OSError, RuntimeError, KeyError, ValueError, subprocess.SubprocessError) as error:
        print(f'RAM voice trial preflight failed: {error}', file=sys.stderr)
        return 1
    print('Verified the RAM overlay, internal disk protection, return timer and volatile modem NV.')
    return 0


if __name__ == '__main__':
    sys.exit(main())
