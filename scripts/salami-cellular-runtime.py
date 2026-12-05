#!/usr/bin/env python3
"""Prepare private NV working copies and initialize the installed Salami modem."""

import configparser
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import time


NV_BASELINE = Path('/var/lib/rmtfs')
NV_WORKING = Path('/run/salami-cellular-nv')
NV_FILES = {
    'modem_fs1': 3145728,
    'modem_fs2': 3145728,
    'modem_fsg': 3145728,
    'modem_fsc': 131072,
    'oem_stanvbk': 20971520,
    'oem_dycnvbk': 20971520,
}


def check_installation():
    compatible = Path('/sys/firmware/devicetree/base/compatible').read_bytes()
    build = Path('/etc/salami-userdata-build').read_text().strip()
    ready = NV_BASELINE.joinpath('.salami-mobile-ready').read_text().strip()
    if not compatible.startswith(b'oneplus,salami\0') or not build or ready != build:
        raise RuntimeError('This installation has no verified Salami cellular baseline')


def prepare_nv():
    for name, size in NV_FILES.items():
        source = NV_BASELINE / name
        destination = NV_WORKING / name
        if source.is_symlink() or not source.is_file() or source.stat().st_size != size:
            raise RuntimeError(f'Invalid baseline file {name}')
        if destination.is_symlink():
            raise RuntimeError(f'Unexpected symlink for {name}')
        if destination.is_file():
            continue
        with tempfile.NamedTemporaryFile(dir=NV_WORKING, delete=False) as output:
            pending = Path(output.name)
            try:
                with source.open('rb') as contents:
                    shutil.copyfileobj(contents, output)
                output.flush()
                os.link(pending, destination)
            finally:
                pending.unlink(missing_ok=True)
    print('Private modem NV working copies are ready')


def qmi(option):
    return subprocess.run(
        ['qmicli', '-d', 'qrtr://0', option], capture_output=True, text=True,
        timeout=8, env=dict(os.environ, LC_ALL='C'),
    )


def wait_for_cards():
    deadline = time.monotonic() + 45
    last_status = None
    while time.monotonic() < deadline:
        try:
            result = qmi('--uim-get-card-status')
        except subprocess.TimeoutExpired:
            continue
        if result.returncode == 0:
            last_status = result.stdout
            primary = re.search(r"Primary GW:\s*slot '\d+'", last_status)
            if primary or select_usim(last_status):
                return last_status
        time.sleep(1)
    if last_status is not None:
        return last_status
    raise RuntimeError('Timed out waiting for the modem SIM service')


def select_usim(cards):
    for slot in re.finditer(r'(?ms)^Slot \[(\d+)\]:\s*\n(.*?)(?=^Slot \[|\Z)', cards):
        if not re.search(r"Card state:\s*'present'", slot[2]):
            continue
        for app in re.split(r'(?m)^\s*Application \[\d+\]:', slot[2])[1:]:
            if not re.search(r"Application type:\s*'usim", app):
                continue
            aid = re.search(r'(?mi)^[ \t]*Application ID:[ \t]*\n[ \t]*((?:[0-9a-f]{2}:){4,31}[0-9a-f]{2})[ \t]*$', app)
            if aid:
                return slot[1], aid[1].replace(':', '')
    return None


def initialize_sim():
    settings = configparser.ConfigParser()
    settings.read('/var/lib/NetworkManager/NetworkManager.state')
    if not settings.getboolean('main', 'WWANEnabled', fallback=True):
        print('NetworkManager has WWAN disabled')
        return

    cards = wait_for_cards()
    if re.search(r"Primary GW:\s*session doesn't exist", cards):
        sim = select_usim(cards)
        if not sim:
            print('No inserted USIM is ready for provisioning')
            return
        slot, aid = sim
        response = qmi('--uim-change-provisioning-session='
                       f'session-type=primary-gw-provisioning,activate=yes,slot={slot},aid={aid}')
        if response.returncode:
            raise RuntimeError(f'The modem refused primary provisioning for SIM slot {slot}')
        print(f'Initialized the primary USIM session on slot {slot}')

    mode = qmi('--dms-get-operating-mode')
    if mode.returncode or "Mode: 'online'" not in mode.stdout:
        if qmi('--dms-set-operating-mode=online').returncode:
            raise RuntimeError('The modem refused the online operating mode')
    print('The modem is prepared for ModemManager')


if __name__ == '__main__':
    actions = {'prepare-nv': prepare_nv, 'initialize-sim': initialize_sim}
    if len(sys.argv) != 2 or sys.argv[1] not in actions:
        raise SystemExit('Usage: salami-cellular-runtime.py prepare-nv|initialize-sim')
    check_installation()
    actions[sys.argv[1]]()
