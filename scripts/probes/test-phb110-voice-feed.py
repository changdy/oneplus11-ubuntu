#!/usr/bin/env python3
"""No calls. Test the dedicated DSP input and the fixed notes with ALSA null."""
import ctypes as c
import errno
from hashlib import sha256
import os
from pathlib import Path
import re
import runpy
from struct import unpack_from
import subprocess
import sys
from tempfile import TemporaryDirectory
from types import SimpleNamespace
from unittest.mock import Mock, patch

HERE = Path(__file__).resolve().parent
probe = runpy.run_path(str(HERE / 'phb110-uplink-tones.py'))
voice = runpy.run_path(str(HERE.parent / 'salami-voice-audio.py'))


def test_source(original, candidate):
    builder = runpy.run_path(str(HERE.parent / 'peripherals/phb110-voice-test-source.py'))
    base, trial = original.read_bytes(), candidate.read_bytes()
    assert builder['source'](base) == trial
    assert sha256(trial).hexdigest() == probe['TOPOLOGY']
    for bad in (base[1:], base[:-1] + bytes([base[-1] ^ 1]), trial):
        try:
            builder['source'](bad)
        except ValueError:
            continue
        raise AssertionError('Unexpected source accepted')
    blocks = builder['blocks']
    new = {(h[3], h[7]): (h, p) for h, p in blocks(trial)}
    for h, data in blocks(base):
        hh, after = new.pop((h[3], h[7]))
        if h[3] == 8:
            assert after[:8] == data[:8] and after[20:] == data[20:]
        elif h[3] in (4, 5) and h[7] == 1:
            assert after.startswith(data) and hh[8] - h[8] == (2 if h[3] == 4 else 3)
        else:
            assert (hh, after) == (h, data)
    assert list(new) == [(7, 3)]
    # Standalone PCMs must pass soc_hw_sanity_check after intersection with
    # snd-soc-dummy-dai. ALSA null alone cannot catch a missing rate mask.
    test_pcm = new[7, 3][1]
    assert unpack_from('<Q5I', test_pcm, 740) == (4, 128, 48000, 48000, 2, 2)
    assert sha256(trial.replace(test_pcm, test_pcm[:748] + b'\0' + test_pcm[749:])).hexdigest() == (
        '27240a538f10964e08ad876964185ceb5436f90d34a764d3b0e0520e94e08dc7')
    with TemporaryDirectory() as tmp:
        conf = Path(tmp) / 'feed.conf'
        subprocess.run(['alsatplg', '-d', candidate, '-o', conf], check=True)
        parsed = conf.read_text()
    assert "dai.'Salami TX Test Playback'.id 3" in parsed
    assert re.search(r"'Salami TX Test Playback' \{\s+formats 'S16_LE'\s+rates '48000'\s+rate_min 48000"
                     r"\s+rate_max 48000\s+channels_min 2\s+channels_max 2\s+\}", parsed)
    modules = {}
    for name, block in re.findall(r"'([^']+):tuple0' \{(.+?)\n\t\}", parsed, re.S):
        t = {int(a): int(b) for a, b in re.findall(r'token(\d+) (\d+)', block)}
        if 201 in t:
            assert t[201] not in modules
            modules[t[201]] = t
    for iid, mid, dest in ((0x458e, 0x07001000, 0x4590), (0x4590, 0x07001005, 0x4591),
                           (0x4591, 0x07001003, 0x458b)):
        t = modules[iid]
        assert [t[k] for k in (1, 2, 100, 200, 206, 207, 208, 209)] == [3, 0x4004, 0x4004, mid, 1, 2, iid, dest]
        assert 212 not in t
    assert modules[0x458b][209] == 0x458c and modules[0x458b][207] == 4
    assert modules[0x455e][209] == 0x458c and modules[0x455e][207] == 2
    routes = [line.strip() for line in parsed.splitlines() if 'stream3.' in line and ',' in line]
    assert len(routes) == 2 and all(line.count('stream3.') == 2 for line in routes)
    print('PASS original streams byte-identical, isolated PCM 3 -> 458b -> 458c:4, no hardware routes')


def test_driver(qdsp):
    code = (qdsp / 'q6apm-dai.c').read_text()
    header = (qdsp / 'audioreach.h').read_text()
    fixture = re.search(r'^#define VOICE_VSID_SUB1\s+0x\w+', header, re.M)[0] + '\n'
    fixture += code[code.index('struct q6apm_dai_data {'):code.index('static const struct snd_pcm_hardware')]
    for name in ('event_handler', 'q6apm_dai_ack', 'salami_test_position'):
        fixture += re.search(r'^static (?:int|void|snd_pcm_uframes_t) ' + name + r'\([^;{]*?\n\{.*?^\}',
                             code, re.S | re.M)[0] + '\n'
    assert 'return salami_test_position(atomic_read(&prtd->test_done)' in code
    with TemporaryDirectory() as tmp:
        (Path(tmp) / 'feed.h').write_text(fixture)
        binary = Path(tmp) / 'test'
        for cc, runner in [('gcc', []), ('aarch64-linux-gnu-gcc', ['qemu-aarch64-static'])]:
            subprocess.run([cc, '-std=gnu11', '-O2', '-static', '-I', tmp, '-Wall', '-Wextra',
                            '-Werror', '-Wno-unused-parameter', Path(__file__).with_suffix('.c'),
                            '-o', binary], check=True)
            subprocess.run([*runner, binary], check=True)


def test_tones():
    s = probe['signal_pcm']()
    assert s.itemsize == 2 and len(s) == 184320 and s[::2] == s[1::2]
    assert max(s) <= 2600 and min(s) >= -2600 and s[0] == s[-1] == 0
    mono = s[::2]
    for note, count in enumerate((200, 300, 400)):
        start = (24 + 52 * note) * 480
        wave = mono[start:start + 19200]
        assert sum(a <= 0 < b for a, b in zip(wave, wave[1:])) == count
        assert not any(mono[start - 5760:start]) and not any(mono[start + 19200:start + 24960])
    send = probe['send']
    for kind in ('ok', 'drop', 'busy', 'xrun', 'end'):
        clock = Mock(now=0.0)
        clock.monotonic = lambda: clock.now
        clock.sleep = lambda n: setattr(clock, 'now', clock.now + n)
        written = []

        def write(data, offset, frames):
            if kind == 'busy':
                return -errno.EAGAIN
            if kind == 'xrun':
                return -errno.EPIPE
            if clock.now < offset / 48000:
                return -errno.EAGAIN
            assert offset * 2 == len(written)
            frames = min(frames, 240)
            written.extend(data[2*offset:2*(offset+frames)])
            return frames

        try:
            count = send(s, write, Mock(side_effect=[-errno.EAGAIN, 0]),
                         lambda: kind != 'end' and (kind != 'drop' or clock.now < 0.4), clock)
        except TimeoutError:
            assert kind == 'busy' and clock.now < 3.01 and not written
        except RuntimeError:
            assert kind in ('drop', 'end', 'xrun')
            if kind == 'drop':
                assert 0 < len(written) < len(s) and clock.now < 0.5
            else:
                assert not written
        else:
            assert kind == 'ok' and count == 92160 and list(s) == written
    print('PASS 1.92s 500/750/1000 Hz stereo, partial writes, EAGAIN, timeout, XRUN and hangup')


def test_pacing():
    for kind in ('fast', 'drain', 'slow_check', 'hangup'):
        clock = Mock(now=0.0)
        clock.monotonic = lambda: clock.now
        clock.sleep = lambda n: setattr(clock, 'now', clock.now + n)
        offsets, reports = [], []

        def write(data, offset, frames):
            assert offset == 480 * len(offsets) and frames == 480
            assert offset + frames <= 3840 + 48000 * clock.now + 1e-5
            offsets.append(offset)
            return frames

        def active():
            if kind == 'slow_check':
                clock.sleep(3.01)
            return kind != 'hangup' or clock.now < .25

        try:
            probe['send'](None, write, lambda: -errno.EAGAIN if kind == 'drain' else 0,
                          active, clock, reports.append)
        except TimeoutError as exc:
            if kind == 'drain':
                assert len(offsets) == 192 and 'during drain' in str(exc)
            else:
                assert kind == 'slow_check' and not offsets and 'max_check=3.010s' in reports[0]
        except RuntimeError:
            assert kind == 'hangup' and .25 <= clock.now < .31
        else:
            assert kind == 'fast' and len(offsets) == 192 and 1.84 <= clock.now <= 1.85
        assert len(reports) == 1 and f'frames={len(offsets) * 480}' in reports[0]
    lib = Mock()
    lib.snd_pcm_drain.return_value = -errno.EAGAIN
    lib.snd_pcm_state.side_effect = [3, 5, 5, 1, 4]
    assert [probe['drain_pcm'](lib, 1) for _ in range(5)] == [-errno.EAGAIN] * 3 + [0, -errno.EPIPE]
    lib.snd_pcm_drain.assert_called_once_with(1)
    print('PASS paced lead, delayed check, stalled drain, hangup, SETUP and XRUN')


def test_guard():
    state = {'Calls': ['/selected'], 'State': 4, 'Direction': 1}
    bus = Mock()

    def rpc(owner, path, interface, method, args, unused, flags, timeout):
        if method == 'GetNameOwner':
            value = ':1.23'
        else:
            assert method == 'Get' and owner == ':1.23' and timeout == 50
            _, key = args
            assert key in state
            assert path == ('/modem' if key in ('Calls', 'OperatorCode', 'RegistrationState') else '/selected')
            value = state[key]
        return SimpleNamespace(unpack=lambda: (value,))

    bus.call_sync.side_effect = rpc
    gio = Mock()
    gio.bus_get_sync.return_value = bus
    glib = SimpleNamespace(Variant=lambda sig, args: args)
    with patch.dict(sys.modules, {'gi.repository': SimpleNamespace(Gio=gio, GLib=glib)}):
        stop = Mock(return_value=False)
        active = probe['guard']('/modem', '/selected', stop)
        assert active()
        for change in ({'State': 3}, {'State': 5}, {'State': 7}, {'Calls': []},
                       {'Calls': ['/other']}, {'Calls': ['/selected', '/other']}):
            with patch.dict(state, change):
                assert not active()
        stop.return_value = True
        assert not active()
        state['Direction'] = 2
        try:
            probe['guard']('/modem', '/selected', stop)
        except RuntimeError:
            pass
        else:
            raise AssertionError('outgoing call accepted')
        stop.return_value = False
        state.update(Number='10000', OperatorCode='46011', RegistrationState=1)
        active = probe['guard']('/modem', '/selected', stop, ct_owner=':1.23')
        assert active()
        for change in ({'Calls': []}, {'Calls': ['/selected', '/other']}, {'State': 5}, {'State': 7}):
            with patch.dict(state, change):
                assert not active()
        for change in ({'Direction': 1}, {'Number': '10001'}, {'OperatorCode': '00000'},
                       {'RegistrationState': 5}, {}):
            with patch.dict(state, change):
                try:
                    probe['guard']('/modem', '/selected', stop, ct_owner=':1.23' if change else ':1.24')
                except RuntimeError:
                    continue
                raise AssertionError('unexpected service call accepted')
    print('PASS incoming default, explicit CT service only, owner, hold, replacement, multiple, removal, SIGTERM')


def test_alsa():
    # Require a private test configuration. Never select the host's default output.
    assert Path(os.environ['ALSA_CONFIG_PATH']).read_text().strip() == 'pcm.null { type null }'
    lib = voice['lib']
    opened = []

    def null(card, device, direction):
        assert (card, device, direction) == ('0', 3, 0)
        pcm = c.c_void_p()
        voice['alsa_call']('snd_pcm_open', c.byref(pcm), b'null', 0, 1)
        opened.append(pcm)
        return pcm

    play = probe['play']
    with patch.dict(play.__globals__, guard=lambda *a, **kw: lambda: True, device=lambda card: 3):
        play(dict(voice, open_pcm=null), 'modem', 'call', '0')
    assert len(opened) == 1 and lib.snd_pcm_writei.restype == c.c_long
    print('PASS libasound null nonblocking playback, no hardware accessed')


if __name__ == '__main__':
    if not __debug__ or len(sys.argv) not in (1, 4):
        sys.exit('Usage: test-phb110-voice-feed.py [ORIGINAL_TPLG TEST_TPLG PATCHED_QDSP6]')
    if len(sys.argv) == 4:
        test_source(Path(sys.argv[1]), Path(sys.argv[2]))
        test_driver(Path(sys.argv[3]))
    test_tones()
    test_pacing()
    test_guard()
    test_alsa()
