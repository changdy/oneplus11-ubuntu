#!/usr/bin/env python3
"""Take one metadata snapshot during an agreed, active PHB110 voice test."""
from hashlib import sha256
import json
from pathlib import Path
import re
import subprocess
import sys

MM = 'org.freedesktop.ModemManager1'
STATUS = Path('/sys/kernel/debug/salami_voice_status')


def require(value):
    if not value:
        raise ValueError('precondition failed')


def command(*args):
    return subprocess.run(args, capture_output=True, text=True, timeout=5, check=True).stdout


def property_value(path, interface, name):
    return json.loads(command('busctl', '--system', '--json=short', '--timeout=3s',
                              'get-property', MM, path, MM + interface, name))['data']


def control(name):
    data = command('/usr/lib/salami/voice/amixer', '-c', '0', 'cget', "name='" + name + "'")
    match = re.search(r': values=([0-9]+)\s*$', data)
    require(match)
    return int(match[1])


def preflight():
    require(Path('/proc/device-tree/model').read_bytes().rstrip(b'\0') == b'OnePlus 11 (salami)')
    require(Path('/etc/salami-userdata-build').read_text().strip() == 'phb110-ubuntu-userdata-20261205T050700Z')
    require(Path('/run/salami-voice-session-once').exists() and Path('/run/salami-voice-ready').is_file())
    for path, digest in (
        ('/sys/kernel/notes', '27ffc4426d6d835b1b5eefed88942f827b15e3239f1eb6652fc42dd916d14395'),
        ('/usr/lib/firmware/qcom/sm8550/oneplus/salami/modem.mdt',
         'c5ca97e5506a5d15ee915b4e62abaee0af461371e5064c04f5e47cb5a7ff518c'),
    ):
        require(sha256(Path(path).read_bytes()).hexdigest() == digest)
    top = Path('/usr/lib/firmware/qcom/sm8550/salamisnd-tplg.bin')
    digest = sha256(top.read_bytes()).hexdigest()
    require(digest in ('d102f7ab7601559a6a0adaa851481e3d12977d1d55b8f39a1629f070814ffad9',
                       '27240a538f10964e08ad876964185ceb5436f90d34a764d3b0e0520e94e08dc7',
                       '53f18ad3ade03b56710bc0fa0e0eb9609b948476e19a587e58da6067b7de54b7',
                       '032bc4be3e34d5546aee6b773847c412d5b332fd9fb1bc3c85877de4098d9adb',
                       '0259946a4e25567ecf588ac86f5d4d8e22d7bb32c505a45ed12a9274af862de5'))
    return digest


def active(modem):
    calls = property_value(modem, '.Modem.Voice', 'Calls')
    live = [(p, property_value(p, '.Call', 'State')) for p in calls]
    (call, state), = [item for item in live if item[1] != 7]
    require(state == 4)
    for pcm in ('pcm4p', 'pcm5c'):
        require(Path('/proc/asound/card0', pcm, 'sub0/status').read_text().splitlines()[0].split()
                == ['state:', 'RUNNING'])
    channels = control('Voice TX Channels')
    require(channels in (1, 2) and control('Voice VSID') == 0)
    return call, channels


def snapshot():
    topology = preflight()
    modem, = json.loads(command('mmcli', '-L', '-J'))['modem-list']
    before = active(modem)
    result = STATUS.read_text()
    require(result.strip() and active(modem) == before)
    return f'topology={topology}\n{result}'


if __name__ == '__main__':
    try:
        print(snapshot(), end='')
    except (ValueError, TypeError, LookupError, OSError, subprocess.SubprocessError):
        sys.exit('No stable PHB110 voice snapshot. Check the trial, call state and diagnostic module.')
