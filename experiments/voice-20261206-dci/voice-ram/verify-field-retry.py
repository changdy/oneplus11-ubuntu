"""Exercise the same-bearer selection and one-shot retry with a synthetic modem."""
from contextlib import redirect_stdout
import importlib.util
from io import StringIO
import json
from pathlib import Path
import subprocess
import sys
import tempfile
from unittest.mock import patch


source = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).with_name('retry-cancelled-ims.py')
spec = importlib.util.spec_from_file_location('retry', source)
retry = importlib.util.module_from_spec(spec)
spec.loader.exec_module(retry)

start = 'DCM-TRACE RX node=0 message=0x0020 flags=0'
stop = 'DCM-TRACE RX node=0 message=0x0021 flags=0'
cancelled = 'Failed to connect: GDBus.Error:org.freedesktop.ModemManager1.Error.Core.Cancelled'
started = start + '\n' + cancelled
assert retry.outstanding_cancelled_request(started)
for journal in ('', start, cancelled, cancelled + '\n' + start, started + '\n' + stop, started + '\n' + start):
    assert not retry.outstanding_cancelled_request(journal)

modem = '/org/freedesktop/ModemManager1/Modem/5'
default = '/org/freedesktop/ModemManager1/Bearer/2'
ims = '/org/freedesktop/ModemManager1/Bearer/3'
generic = {'primary-port': 'qrtr0', 'state': 'connected', 'bearers': [default, ims]}
info = {'modem': {'generic': generic, '3gpp': {'registration-state': 'home'}}}
bearers = {
    default: {'properties': {'apn': 'ctnet', 'ip-type': 'ipv4v6'}, 'status': {'connected': 'yes'}},
    ims: {'properties': {'apn': 'ims', 'ip-type': 'ipv6'}, 'status': {'connected': 'no'}},
}


def mm(option, *args):
    if option == '-L':
        return {'modem-list': [modem]}
    if option == '-m' and args == (modem,):
        return info
    if option == '-b':
        return {'bearer': bearers[args[0]]}
    raise AssertionError(option)


calls = []
def command(*args):
    if args[0] == 'busctl':
        return json.dumps({'data': calls})
    if args[0] == 'systemctl':
        return 'active' if 'is-active' in args else 'a' * 32
    if args[0] == 'findmnt':
        return 'overlay'
    if args[0] == 'journalctl':
        return started if '-u' not in args else 'failed: prefix-unavailable'
    raise AssertionError(args)


with patch.object(retry, 'mm', mm), patch.object(retry, 'command', command):
    assert retry.select_bearer() == ims
    calls.append('/org/freedesktop/ModemManager1/Call/0')
    assert retry.select_bearer() is None
    calls.clear()
    for field, value in (('primary-port', 'other'), ('state', 'enabling'), ('bearers', [ims, ims])):
        with patch.dict(generic, {field: value}):
            assert retry.select_bearer() is None
    with patch.dict(bearers[ims]['status'], {'connected': 'yes'}):
        assert retry.select_bearer() is None

    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        (root / 'boot-id').write_text(retry.TRIAL)
        (root / 'field-return').touch()
        uptime = root / 'uptime'
        uptime.write_text('84.00 100.00')
        def path(name):
            return {'/run/salami-voice-ram': root, '/proc/uptime': uptime}[name]
        requests = []
        def run(args, **kwargs):
            if args[0] == 'mmcli':
                assert args == ['mmcli', '-b', ims, '--connect', '--timeout=16']
                requests.append(args)
                return subprocess.CompletedProcess(args, 1, '', 'org.freedesktop.ModemManager1.Error.MobileEquipment.Failed')
            assert args[0] in ('/usr/lib/salami/check-ims', 'sleep')
            return subprocess.CompletedProcess(args, 0)
        with patch.object(retry, 'Path', path), patch.object(retry.subprocess, 'run', run):
            output = StringIO()
            with redirect_stdout(output):
                retry.main()
                retry.main()
            assert len(requests) == 1
            assert 'connected=no' in output.getvalue() and 'prefix-unavailable' in output.getvalue()
print('PASS: fresh activation, stop/restart, home registration, idle calls, unique IPv6 IMS bearer, one retry, failure cause')
