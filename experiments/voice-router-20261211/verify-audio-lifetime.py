import argparse
import ast
from contextlib import nullcontext
from ctypes import byref, c_void_p
import json
from pathlib import Path
import re
import subprocess
from types import SimpleNamespace


names = {'voice_devices', 'call_property', 'call_state', 'call_states', 'wait_for_call',
         'require_idle_call_audio', 'hold_graph', 'interrupt', 'open_pcm', 'configure_pcm', 'start_hostless',
         'set_voice_output', 'main'}
source = (Path(__file__).resolve().parents[2] / 'scripts/salami-voice-audio.py').read_text(encoding='utf-8')
parsed = ast.parse(source)
functions = [node for node in parsed.body if isinstance(node, ast.FunctionDef) and node.name in names]
constants = {'PLAYBACK_ROUTE', 'VOICE_ROUTES', 'MIC_INPUTS', 'STOCK_MIC_GAIN'}
functions += [
    node for node in parsed.body if isinstance(node, ast.Assign)
    and isinstance(node.targets[0], ast.Name) and node.targets[0].id in constants
]
code = compile(ast.Module(body=functions, type_ignores=[]), 'audio-graph-probe.py', 'exec')
modem = '/org/freedesktop/ModemManager1/Modem/0'
call = '/org/freedesktop/ModemManager1/Call/1'
pcm = '02-04: MultiMedia5 Playback : playback 1\n02-05: MultiMedia6 Capture : capture 1\n'


def run_trial(states, *, failed_capture=False, failed_capture_setup=False, loopback=False, lost_modem=False,
              state_read_error=False, active_call=None, downlink=False, failed_start=False, observer_hangup=False,
              mic=None, output=None, stock_mic_gain=False, missing_slot=False, until_hangup=False, signal_on_restore=False):
    events = []
    index = 0
    clock = 0
    removed = False

    def step(seconds):
        nonlocal clock
        if observer_hangup and ('pcm-start', 5) in events:
            env['interrupt'](15, None)
        clock += seconds

    def fake_path(name):
        if name == '/proc/device-tree/compatible':
            return SimpleNamespace(read_text=lambda: 'oneplus,salami\x00')
        if name == '/proc/asound/pcm':
            return SimpleNamespace(read_text=lambda: pcm)
        return Path(name)

    def bus(args, **kwargs):
        nonlocal index, removed
        assert args[:5] == ['busctl', '--system', '--json=short', '--timeout=3s', 'get-property']
        assert args[5] == 'org.freedesktop.ModemManager1'
        path, _, field = args[-3:]
        if field == 'Calls':
            assert path == modem
            if lost_modem and ('pcm-open', 5, 1) in events:
                return subprocess.CompletedProcess(args, 1, '', 'Failed to get property Calls: Unknown object')
            visible = [] if removed else [call]
            removed = False
            return subprocess.CompletedProcess(args, 0, json.dumps({'type': 'ao', 'data': visible}), '')
        assert field == 'State' and path == call
        state = states[min(index, len(states) - 1)]
        index += 1
        events.append(('call-state', state))
        if state is None:
            removed = not state_read_error
            return subprocess.CompletedProcess(args, 1, '', 'Failed to get property State')
        return subprocess.CompletedProcess(args, 0, json.dumps({'type': 'i', 'data': state}), '')

    def command(*args):
        if args == ('mmcli', '-L', '-J'):
            return json.dumps({'modem-list': [modem]})
        if args[-1] == 'controls':
            return "" if missing_slot else "numid=99,iface=MIXER,name='MultiMedia5 Right Slot Switch'"
        events.append(args[:1] + args[-2:])
        if signal_on_restore and args[0] == 'alsactl' and args[-2] == 'restore':
            env['interrupt'](15, None)
            events.append(('restore-complete',))
        return ''

    def alsa_call(name, *args):
        if name == 'snd_pcm_open':
            assert args[1] in (b'hw:2,4', b'hw:2,5')
            device, direction = int(args[1][-1:]), args[2]
            events.append(('pcm-open', device, direction))
            if direction == 1 and failed_capture:
                raise RuntimeError('fixture capture busy')
            args[0]._obj.value = device
        elif name == 'snd_pcm_hw_params_malloc':
            args[0]._obj.value = 10
        elif name == 'snd_pcm_hw_params':
            device = args[0].value
            events.append(('pcm-hw-params', device))
            if device == 5 and failed_capture_setup:
                raise RuntimeError('fixture failed capture configuration')
        elif name == 'snd_pcm_sw_params_malloc':
            args[0]._obj.value = 12
        elif name == 'snd_pcm_sw_params_get_boundary':
            args[1]._obj.value = 65536
        elif name == 'snd_pcm_sw_params_set_stop_threshold':
            assert args[2].value == 65536
            events.append(('stop-threshold', args[0].value))
        elif name == 'snd_pcm_start':
            events.append(('pcm-start', args[0].value))
            if failed_start:
                raise RuntimeError('fixture failed PCM START')
        elif name in ('snd_pcm_sw_params_current', 'snd_pcm_sw_params'):
            assert args[0].value == 4
        else:
            assert name == 'snd_pcm_hw_params_any' or name.startswith('snd_pcm_hw_params_set_'), name

    env = dict(argparse=argparse, json=json, re=re, Path=fake_path,
               subprocess=SimpleNamespace(run=bus), time=SimpleNamespace(monotonic=lambda: clock, sleep=step),
               signal=SimpleNamespace(signal=lambda *_: None, SIGTERM=15, SIGINT=2),
               tempfile=SimpleNamespace(TemporaryDirectory=lambda **kwargs: nullcontext('fixture')),
               MM='org.freedesktop.ModemManager1', ACTIVE=4, TERMINATED=7, stop_requested=False,
               command=command, lock_audio=nullcontext,
               ptr=c_void_p, frames=c_void_p, c=SimpleNamespace(byref=byref), alsa_call=alsa_call,
               lib=SimpleNamespace(snd_pcm_close=lambda handle: events.append(('pcm-close', handle.value)),
                                   snd_pcm_sw_params_free=lambda handle: None,
                                   snd_pcm_hw_params_free=lambda handle: events.append(('pcm-params-free', handle.value))))
    exec(code, env)
    import sys
    argv = sys.argv
    mode = ['--active-call', active_call] if active_call else ['--loopback' if loopback else '--follow-call']
    duration = ['--until-hangup'] if until_hangup else ['--seconds', '2']
    sys.argv = ['probe.py', *mode, *duration, '--wait-timeout', '2']
    if downlink:
        sys.argv.append('--downlink-only')
    if mic is not None:
        sys.argv.extend(('--mic', mic))
    if output is not None:
        sys.argv.extend(('--output', output))
    if stock_mic_gain:
        sys.argv.append('--stock-mic-gain')
    error = None
    try:
        env['main']()
    except (RuntimeError, TimeoutError, SystemExit) as exc:
        error = exc
    finally:
        sys.argv = argv
    return events, error


events, error = run_trial([2, 4, 4, None])
assert error is None
assert events.index(('call-state', 4)) < events.index(('alsactl', 'store', '2'))
assert ('pcm-open', 4, 0) in events and ('pcm-open', 5, 1) in events
assert events.index(('pcm-open', 5, 1)) < events.index(('pcm-hw-params', 4))
assert [event for event in events if event[0] == 'pcm-hw-params'] == [('pcm-hw-params', 4), ('pcm-hw-params', 5)]
assert events.index(('pcm-hw-params', 5)) < events.index(('stop-threshold', 4)) < events.index(('pcm-start', 4)) < events.index(('pcm-start', 5))
assert events[-4:] == [('call-state', None), ('pcm-close', 5), ('pcm-close', 4), ('alsactl', 'restore', '2')]

events, error = run_trial([4, 4, None], state_read_error=True)
assert str(error) == 'ModemManager State query failed: Failed to get property State'
assert events[-4:] == [('call-state', None), ('pcm-close', 5), ('pcm-close', 4), ('alsactl', 'restore', '2')]

events, error = run_trial([4, 4, None], active_call=call)
assert error is None and ('pcm-open', 5, 1) in events
assert events.index(('pcm-start', 5)) < events.index(('amixer', "name='MultiMedia5 Right Slot Switch'", 'on'))
assert events[-3:] == [('pcm-close', 5), ('pcm-close', 4), ('alsactl', 'restore', '2')]
events, error = run_trial([4], active_call=call, observer_hangup=True)
assert error is None
assert events[-3:] == [('pcm-close', 5), ('pcm-close', 4), ('alsactl', 'restore', '2')]
for state, target in ((2, call), (4, call[:-1] + '2')):
    events, error = run_trial([state], active_call=target)
    assert str(error) == 'The selected call must be the only active call'
    assert events == [('call-state', state)]

events, error = run_trial([4], failed_capture=True)
assert str(error) == 'fixture capture busy'
assert not any(event[0] == 'pcm-hw-params' for event in events)
assert events[-2:] == [('pcm-close', 4), ('alsactl', 'restore', '2')]

events, error = run_trial([4], failed_capture_setup=True)
assert str(error) == 'fixture failed capture configuration'
assert events[-5:] == [('pcm-hw-params', 5), ('pcm-params-free', 10), ('pcm-close', 5), ('pcm-close', 4),
                      ('alsactl', 'restore', '2')]

events, error = run_trial([4, None])
assert isinstance(error, RuntimeError)
assert events == [('call-state', 4), ('call-state', None)]

events, error = run_trial([2])
assert isinstance(error, TimeoutError)
assert all(event == ('call-state', 2) for event in events)

events, error = run_trial([7], loopback=True)
assert error is None
assert ('amixer', "name='Voice VSID'", 'Loopback1') in events
assert ('amixer', "name='MultiMedia5 Right Slot Switch'", 'on') not in events
assert ('pcm-open', 4, 0) in events and ('pcm-open', 5, 1) in events
assert events.index(('pcm-open', 5, 1)) < events.index(('pcm-hw-params', 4))
assert events[-3:] == [('pcm-close', 5), ('pcm-close', 4), ('alsactl', 'restore', '2')]

events, error = run_trial([4], loopback=True)
assert str(error) == 'A call appeared during the loopback trial'
assert events == [('call-state', 4)]

events, error = run_trial([None, 3], loopback=True)
assert str(error) == 'A call appeared during the loopback trial'
assert events[-4:] == [('call-state', 3), ('pcm-close', 5), ('pcm-close', 4), ('alsactl', 'restore', '2')]
events, error = run_trial([None], loopback=True, lost_modem=True)
assert str(error) == 'ModemManager Calls query failed: Failed to get property Calls: Unknown object'
assert events[-3:] == [('pcm-close', 5), ('pcm-close', 4), ('alsactl', 'restore', '2')]
print('Verified two opens before configuration, one prepare per direction, and mixer recovery for failure, hangup, and loopback interruption')
events, error = run_trial([4, 4, None], active_call=call, downlink=True)
assert error is None
assert ('pcm-open', 5, 1) not in events and ('amixer', "name='MultiMedia6 Mixer TX_CODEC_DMA_TX_3'", '1,1') not in events
assert events.index(('pcm-hw-params', 4)) < events.index(('pcm-start', 4)) < events.index(('amixer', "name='MultiMedia5 Right Slot Switch'", 'on'))
assert events[-2:] == [('pcm-close', 4), ('alsactl', 'restore', '2')]
events, error = run_trial([4], active_call=call, downlink=True, failed_start=True)
assert str(error) == 'fixture failed PCM START'
assert events[-2:] == [('pcm-close', 4), ('alsactl', 'restore', '2')]
print('Verified the receive-only call starts the LPASS backend, preserves the measurement microphone, and restores the speaker route on hangup or START failure')

for mode, expected in (
    ('stereo', ('SWR_MIC1', 'SWR_MIC0')),
    ('main', ('SWR_MIC0', 'SWR_MIC0')),
    ('secondary', ('SWR_MIC1', 'SWR_MIC1')),
):
    events, error = run_trial([4, 4, None], active_call=call, mic=mode, output='earpiece', stock_mic_gain=True)
    assert error is None, (mode, error)
    for mux, value in enumerate(expected):
        assert events.index(('amixer', f"name='TX SMIC MUX{mux}'", value)) < events.index(('pcm-open', 5, 1))
    for control, level in (('ADC1 Volume', '6'), ('ADC4 Volume', '6'), ('TX_DEC0 Volume', '84'), ('TX_DEC1 Volume', '84')):
        assert events.index(('amixer', f"name='{control}'", level)) < events.index(('pcm-open', 5, 1))
    assert events.index(('pcm-start', 5)) < events.index(('amixer', "name='MultiMedia5 Right Slot Switch'", 'off'))
    assert events[-3:] == [('pcm-close', 5), ('pcm-close', 4), ('alsactl', 'restore', '2')]

events, error = run_trial([4, 4], active_call=call, downlink=True, mic='main')
assert isinstance(error, SystemExit) and error.code == 2 and not events
events, error = run_trial([4, 4], active_call=call, downlink=True, missing_slot=True)
assert str(error) == 'Exactly one MultiMedia5 right speaker slot control is required'
assert events[-2:] == [('pcm-close', 4), ('alsactl', 'restore', '2')]
print('Verified all three microphone mappings, stock gains before PCM open, earpiece gating after START, and mixer restore on slot lookup failure')

# At the mocked 250 ms cadence this call lasts over 125 seconds.
events, error = run_trial([4, 4] + [4] * 500 + [7], active_call=call, until_hangup=True)
assert error is None, error
assert events[-4:] == [('call-state', 7), ('pcm-close', 5), ('pcm-close', 4), ('alsactl', 'restore', '2')]
print('PASS: hostless session stays open past 120 seconds and restores at hangup')

import runpy
from tempfile import TemporaryDirectory
with TemporaryDirectory() as tmp:
    lock_path = Path(tmp) / 'fixture.lock'
    actual = runpy.run_path('scripts/salami-voice-audio.py')['lock_audio']
    actual.__wrapped__.__globals__['Path'] = lambda name: lock_path
    with actual():
        try:
            with actual():
                raise AssertionError('simultaneous ownership')
        except RuntimeError as error:
            assert 'already owns' in str(error)
    with actual():
        pass
print('PASS: mixer lock excludes another helper and releases on exit')

events, error = run_trial([4, 4, 7], active_call=call, until_hangup=True, signal_on_restore=True)
assert error is None, error
assert events[-4:] == [('pcm-close', 5), ('pcm-close', 4), ('alsactl', 'restore', '2'), ('restore-complete',)]
print('PASS: SIGTERM during mixer restore leaves cleanup running to completion')
