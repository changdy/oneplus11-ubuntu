#!/usr/bin/env python3
"""Verify Salami's hostless PCM geometry, start order, and failure cleanup.

Run with ALSA_CONFIG_PATH pointing to a private 'pcm.null { type null }'
configuration to exercise libasound in addition to the mocked hardware.
"""
import ctypes as c
import os
from pathlib import Path
import runpy
import sys
from tempfile import TemporaryDirectory
from unittest.mock import Mock, patch

voice = runpy.run_path(str(Path(__file__).resolve().parents[1] / 'salami-voice-audio.py'))
main = voice['main']
modem = '/org/freedesktop/ModemManager1/Modem/0'
call = '/org/freedesktop/ModemManager1/Call/1'


def exercise(mono=False, *, abort=None, downlink=False, incoming=False, answered=True, paired=False,
             source=False, format_trial=False):
    events = []

    def invoke(name, *args):
        if name == 'snd_pcm_hw_params_set_channels':
            events.append(('channels', args[0], args[2]))
        elif name == 'snd_pcm_hw_params_set_period_size':
            events.append(('period', args[0], args[2]))
        elif name == 'snd_pcm_hw_params':
            events.append(('prepare', args[0]))
        elif name == 'snd_pcm_sw_params_get_boundary':
            args[1]._obj.value = 65536
        elif name in ('snd_pcm_sw_params_set_start_threshold', 'snd_pcm_sw_params_set_stop_threshold'):
            assert args[2].value == 65536
            events.append((name.split('_')[-2], args[0]))
        elif name == 'snd_pcm_start':
            events.append(('start-pcm', args[0]))
        if events and events[-1] == abort:
            raise RuntimeError('simulated ALSA error')

    def command(*args):
        if args[0] == 'mmcli':
            return '{"modem-list": ["' + modem + '"]}'
        if args[0] == 'alsactl':
            events.append((args[-2],))
        if args[-1] == 'controls' and paired:
            return "numid=55,iface=MIXER,name='Voice TX Channels'"
        if args[-2] == "name='Voice TX Channels'":
            events.append(('declare', args[-1]))
            if events[-1] == abort:
                raise RuntimeError('simulated ALSA error')
        return ''

    def opened(card, device, direction):
        events.append(('open', device))
        return device

    def output(card, value):
        events.append(('speaker', value))

    def test_source(selected_modem, selected_call, card):
        assert (selected_modem, selected_call, card) == (modem, call, '0')
        events.append(('source',))

    lib = Mock()
    lib.snd_pcm_close.side_effect = lambda pcm: events.append(('close', pcm))
    with TemporaryDirectory() as temp:
        base = Path(temp)
        (base / 'compatible').write_bytes(b'oneplus,salami\0')
        (base / 'pcm').write_text('00-04: MultiMedia5 Playback : playback 1\n'
                                  '00-05: MultiMedia6 Capture : capture 1\n')
        argv = ['voice-audio', '--active-call', call, '--until-hangup']
        if incoming:
            argv = ['voice-audio', '--ringing-call', call]
            for i in (0, 1):
                p = base / f'card0/pcm{i}p/sub0/status'
                p.parent.mkdir(parents=True)
                p.write_text('closed\n')
        if mono:
            argv += ['--tx-channels', '1']
        if downlink:
            argv += ['--downlink-only']
        clock = Mock()
        clock.monotonic.side_effect = [0, 1, 2, 8]
        with patch.object(sys, 'argv', argv), patch.dict(main.__globals__,
                Path=lambda name: base if name == '/proc/asound' else base / Path(name).name,
                command=command, time=clock, call_property=lambda *_: 1,
                call_states=lambda _: [(call, 3 if incoming else 4)],
                call_state=Mock(side_effect=[3, 4 if answered else 3] if incoming else [4]),
                hold_graph=lambda *_: events.append(('hold',)), set_voice_output=output, signal=Mock(),
                open_pcm=opened, alsa_call=invoke, lib=lib, os=Mock(),
                tempfile=Mock(TemporaryDirectory=lambda **_: TemporaryDirectory(dir=base))):
            try:
                main(test_source=test_source if source else None,
                     before_tx_prepare=test_source if format_trial else None)
            except RuntimeError as exc:
                assert abort and str(exc) == 'simulated ALSA error'
            else:
                assert abort is None
    return events


for mono in (False, True):
    events = exercise(mono)
    assert events[:3] == [('store',), ('open', 4), ('open', 5)]
    assert ('channels', 4, 2) in events and ('period', 4, 480) in events
    assert ('channels', 5, 1 if mono else 2) in events
    assert ('period', 5, 960 if mono else 480) in events
    assert (events.index(('start-pcm', 4)) < events.index(('prepare', 5))) == mono
    assert events.index(('start-pcm', 4)) < events.index(('start-pcm', 5))
    if mono:
        for dev in (4, 5):
            assert ('start', dev) in events and ('stop', dev) in events
    assert events[-5:] == [('speaker', 'speaker'), ('hold',), ('close', 5), ('close', 4), ('restore',)]
    for abort in (('prepare', 5), ('start-pcm', 4), ('start-pcm', 5)):
        assert exercise(mono, abort=abort)[-3:] == [('close', 5), ('close', 4), ('restore',)]
    declaration = ('declare', 'One' if mono else 'Two')
    assert exercise(mono, paired=True) == events[:1] + [declaration] + events[1:]
    assert exercise(mono, paired=True, abort=declaration) == [('store',), declaration, ('restore',)]

assert ('open', 5) not in exercise(downlink=True)
assert exercise(paired=True, source=True)[-6:] == [
    ('speaker', 'speaker'), ('source',), ('hold',), ('close', 5), ('close', 4), ('restore',)]
assert ('source',) not in exercise(paired=True, source=True, abort=('start-pcm', 5))
assert ('source',) not in exercise(paired=True)
ordered = exercise(paired=True, format_trial=True)
assert ordered.count(('source',)) == 1
assert ordered.index(('prepare', 4)) < ordered.index(('source',)) < ordered.index(('prepare', 5))
print('PASS optional TX format callback between RX prepare and TX prepare')
print('PASS digital test only by explicit callback after both starts, ordinary calls unchanged')
assert exercise(downlink=True, paired=True) == exercise(downlink=True)
print('PASS TX count before open, mixer failure, old driver and playback-only compatibility')
for answered in (True, False):
    events = exercise(True, incoming=True, answered=answered)
    assert (('hold',) in events) == answered
    assert events[-3:] == [('close', 5), ('close', 4), ('restore',)]
print('PASS incoming pre-answer activation and unanswered timeout')
print('PASS mono TX, stereo RX, period bytes, startup order, duplex fallback, cleanup')

if os.environ.get('ALSA_CONFIG_PATH'):
    lib = voice['lib']
    for channels in (1, 2):
        pcm = c.c_void_p()
        voice['alsa_call']('snd_pcm_open', c.byref(pcm), b'null', 1, 1)
        try:
            voice['configure_pcm'](pcm, channels)
            size, period = c.c_ulong(), c.c_ulong()
            assert lib.snd_pcm_get_params(pcm, c.byref(size), c.byref(period)) == 0
            assert period.value * channels * 2 == 1920 and size.value == 2 * period.value
            voice['start_hostless'](pcm, playback=False, explicit_start=True)
            assert lib.snd_pcm_state(pcm) == 3
        finally:
            lib.snd_pcm_close(pcm)
    print('PASS libasound capture with 960 mono and 480 stereo frames')
