#!/usr/bin/env python3
"""Retry the IMS bearer already assigned by DCM after a cancelled cold-start connect."""

import json
from pathlib import Path
import re
import subprocess
import time


TRIAL = 'phb110-voice-ram-20261206T035440Z'
MM = 'org.freedesktop.ModemManager1'


def command(*args):
    return subprocess.check_output(args, text=True, timeout=5)


def mm(*args):
    return json.loads(command('mmcli', *args, '-J'))


def select_bearer():
    modems = mm('-L')['modem-list']
    if len(modems) != 1:
        return None

    modem_path = modems[0]
    modem = mm('-m', modem_path)['modem']
    generic = modem['generic']
    if (generic.get('primary-port') != 'qrtr0'
            or generic.get('state') not in ('registered', 'connected')
            or modem.get('3gpp', {}).get('registration-state') != 'home'):
        return None

    calls = json.loads(command(
        'busctl', '--system', '--json=short', '--timeout=3s', 'get-property',
        MM, modem_path, f'{MM}.Modem.Voice', 'Calls',
    )).get('data')
    if calls != []:
        return None

    ims_paths = []
    for path in generic.get('bearers', []):
        bearer = mm('-b', path)['bearer']
        props = bearer.get('properties', {})
        if props.get('apn', '').lower() != 'ims':
            continue
        if (props.get('ip-type') != 'ipv6'
                or bearer.get('status', {}).get('connected') not in ('no', False)):
            return None
        ims_paths.append(path)
    if len(ims_paths) == 1:
        return ims_paths[0]
    return None


def main():
    trial = Path('/run/salami-voice-ram')
    if (trial.joinpath('boot-id').read_text().strip() != TRIAL
            or not trial.joinpath('field-return').is_file()
            or command('findmnt', '-rn', '--mountpoint', '/', '-o', 'FSTYPE').strip() != 'overlay'
            or command('systemctl', 'is-active', 'salami-voice-ram-return.timer').strip() != 'active'
            or float(Path('/proc/uptime').read_text().split()[0]) > 124):
        raise SystemExit('FIELD: current boot or remaining trial time did not permit an IMS retry')

    invocation = command('systemctl', 'show', '81voltd.service', '-p', 'InvocationID', '--value').strip()
    if not re.fullmatch(r'[0-9a-f]{32}', invocation):
        raise SystemExit('FIELD: DCM service has no current invocation')
    journal = command('journalctl', '-b', f'_SYSTEMD_INVOCATION_ID={invocation}', '--no-pager', '-o', 'cat')
    if not outstanding_cancelled_request(journal):
        raise SystemExit('FIELD: expected DCM activation followed by cancellation was not seen')

    bearer_path = select_bearer()
    if bearer_path is None:
        raise SystemExit('FIELD: no unique disconnected IPv6 IMS bearer on an idle registered modem')
    if not re.fullmatch(r'/org/freedesktop/ModemManager1/Bearer/[0-9]+', bearer_path):
        raise SystemExit('FIELD: unexpected IMS bearer object path')

    marker = trial / 'ims-retry-attempted'
    try:
        marker.touch(exist_ok=False)
    except FileExistsError:
        return
    print(f'FIELD: retrying DCM-assigned IPv6 IMS bearer {bearer_path.rsplit("/", 1)[1]} after LTE registration', flush=True)
    start = time.monotonic()
    result = subprocess.run(
        ['mmcli', '-b', bearer_path, '--connect', '--timeout=16'],
        capture_output=True, text=True, timeout=18,
    )
    status = mm('-b', bearer_path)['bearer']['status'].get('connected')
    print(f'FIELD: IMS bearer retry exit={result.returncode} connected={status} elapsed={time.monotonic() - start:.2f}s', flush=True)
    if result.returncode:
        error = re.search(
            r'org\.freedesktop\.ModemManager1\.Error\.[A-Za-z0-9_.]+',
            result.stderr,
        )
        if error:
            print(f'FIELD: IMS bearer retry error={error[0]}', flush=True)
        messages = result.stderr + command(
            'journalctl', '-b', '-u', 'ModemManager.service', '--no-pager', '-o', 'cat', '-n', '22',
        )
        reasons = re.findall(
            r'prefix-unavailable|pdn-ipv[46]-call-disallowed|network-failure|call-already-present|'
            r'call-end-reason \([0-9]+,[ ]*[0-9]+\)|QMI protocol error \([0-9]+\)', messages,
            flags=re.IGNORECASE,
        )
        for reason in dict.fromkeys(reasons):
            print(f'FIELD: recent bearer diagnostic {reason}', flush=True)
    for delay in range(3):
        subprocess.run(['/usr/lib/salami/check-ims', '--pdp'], timeout=4, check=False)
        if delay < 2:
            subprocess.run(['sleep', '2'], check=True)


def outstanding_cancelled_request(journal):
    start = journal.rfind('DCM-TRACE RX node=0 message=0x0020 flags=0')
    stop = journal.rfind('DCM-TRACE RX node=0 message=0x0021 flags=0')
    if start <= stop:
        return False
    return 'Failed to connect: GDBus.Error:org.freedesktop.ModemManager1.Error.Core.Cancelled' in journal[start:]


if __name__ == '__main__':
    try:
        main()
    except (OSError, KeyError, ValueError, subprocess.SubprocessError) as failure:
        raise SystemExit(f'FIELD: IMS bearer retry ended with {type(failure).__name__}') from None
