#!/usr/bin/env python3
"""Temporarily enable the IMS mobile data setting on the external Salami trial root."""

import argparse
import fcntl
import os
from pathlib import Path
import runpy
import socket
import struct
import subprocess
import sys
import time


PAYLOAD = Path('/run/salami-ims-dial-payload')
RADIO_TRIAL = '/usr/lib/salami/voice-radio-trial'
RUNTIME = Path('/run/salami-ims-mobile-data')
RECOVERY = 'salami-ims-mobile-data-restore.service'
BEFORE = b'\x00'
ENABLED = b'\x01'
SETTINGS = (0x13, 0x19, 0x11, 0x1B)


def command(*args):
    return subprocess.check_output(args, text=True, timeout=15).strip()


def verify_radio():
    command(RADIO_TRIAL, 'verify')
    pid = int(command('systemctl', 'show', '--property=MainPID', '--value', 'rmtfs.service'))
    if pid < 1:
        raise RuntimeError('rmtfs must be running on the external RAM NV copy')
    argv = Path(f'/proc/{pid}/cmdline').read_bytes().strip(b'\0').split(b'\0')
    if argv != [b'/usr/bin/rmtfs', b'-o', b'/run/salami-voice-radio/nv', b'-s']:
        raise RuntimeError('rmtfs is using an unexpected NV path')


def mobile_settings(value=None):
    protocol = runpy.run_path(str(PAYLOAD / 'check-ims'))
    endpoint = protocol['qrtr_endpoint'](command('qrtr-lookup'), 18, 0)
    request = protocol['request']
    with socket.socket(socket.AF_QIPCRTR, socket.SOCK_DGRAM) as client:
        request(client, endpoint, 1, 0x98, struct.pack('<BHI', 1, 4, 0))
        if value is not None:
            # PHB110 COS15 writes TLV 0x12 in 0x8f and reads it back as 0x13 in 0x90.
            request(client, endpoint, 2, 0x8f, struct.pack('<BH', 0x12, 1) + value)
        reply = request(client, endpoint, 3, 0x90)
    return tuple(reply.get(tag) for tag in SETTINGS)


def restore(pending):
    if not pending.exists():
        return
    if mobile_settings()[0] != BEFORE and mobile_settings(BEFORE)[0] != BEFORE:
        raise RuntimeError('Could not verify that the original IMS mobile data setting was restored')
    pending.unlink()
    print('Original IMS mobile data setting restored.', flush=True)


def start(pending, seconds):
    if pending.exists():
        raise RuntimeError('An earlier IMS mobile data trial still needs to restore the original setting')
    before = mobile_settings()
    if before[0] == ENABLED:
        print('IMS mobile data is already enabled.', flush=True)
        return
    if before != (BEFORE, ENABLED, ENABLED, ENABLED):
        raise RuntimeError('Expected disabled IMS mobile data and an enabled IMS service, voice and SMS')

    deadline = time.monotonic() + seconds
    command('systemd-run', '--quiet', '--collect', f'--unit={RECOVERY}', '--property=Type=exec',
            '--property=Restart=on-failure', '--property=RestartSec=5s',
            PAYLOAD / 'ims-mobile-data-trial', 'restore', '--deadline', str(deadline))
    command('systemctl', 'is-active', '--quiet', RECOVERY)
    pending.touch(exist_ok=False)
    try:
        if mobile_settings(ENABLED) != (ENABLED, *before[1:]):
            raise RuntimeError('The IMS mobile data change did not read back with the original service settings')
    except BaseException:
        restore(pending)
        command('systemctl', 'stop', RECOVERY)
        raise
    print(f'IMS mobile data enabled and read back. Restore is scheduled in {seconds} seconds.', flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    actions = parser.add_subparsers(dest='action', required=True)
    activate = actions.add_parser('start', help='Enable only if the modem explicitly reports disabled')
    activate.add_argument('--seconds', type=int, default=180, help='Seconds until automatic restoration (30–600)')
    recovery = actions.add_parser('restore', help='Restore the prior setting now')
    recovery.add_argument('--deadline', type=float, help=argparse.SUPPRESS)
    args = parser.parse_args()
    if args.action == 'start' and not 30 <= args.seconds <= 600:
        parser.error('--seconds must be between 30 and 600')
    try:
        if args.action == 'restore' and args.deadline is not None:
            time.sleep(max(0, args.deadline - time.monotonic()))
        verify_radio()
        os.umask(0o077)
        RUNTIME.mkdir(mode=0o700, exist_ok=True)
        with (RUNTIME / 'lock').open('a', encoding='ascii') as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            pending = RUNTIME / 'restore-needed'
            if args.action == 'start':
                start(pending, args.seconds)
            else:
                restore(pending)
                if args.deadline is None and subprocess.run(
                    ['systemctl', 'is-active', '--quiet', RECOVERY], check=False
                ).returncode == 0:
                    command('systemctl', 'stop', RECOVERY)
    except (OSError, RuntimeError, ValueError, subprocess.SubprocessError) as error:
        print(f'IMS mobile data trial failed: {error}', file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
