#!/usr/bin/env python3
"""Test an already-connected call. Standalone use is incoming only. Never dial or answer."""
from array import array
import ctypes as c
import errno
from hashlib import sha256
from math import cos, pi, sin
from pathlib import Path
import re
import runpy
import time

TOPOLOGY = '53f18ad3ade03b56710bc0fa0e0eb9609b948476e19a587e58da6067b7de54b7'
TX_MODE = '032bc4be3e34d5546aee6b773847c412d5b332fd9fb1bc3c85877de4098d9adb'
RATE, PERIOD, PERIODS = 48000, 480, 8
TOTAL = 192 * PERIOD
MM = 'org.freedesktop.ModemManager1'


def signal_pcm():
    # Three separate notes with 10 ms raised cosine fades. Peak -22 dBFS.
    data = array('h', [0]) * (2 * TOTAL)
    for note, hz in enumerate((500, 750, 1000)):
        start = (24 + 52 * note) * PERIOD
        for i in range(40 * PERIOD):
            edge = min(i, 40 * PERIOD - 1 - i, PERIOD)
            gain = (1 - cos(pi * edge / PERIOD)) / 2
            sample = round(2600 * gain * sin(2 * pi * hz * i / RATE))
            data[2 * (start + i)] = data[2 * (start + i) + 1] = sample
    return data


def device(card):
    if not Path('/run/salami-voice-session-once').is_file():
        raise RuntimeError('Test overlay not selected')
    top = Path('/usr/lib/firmware/qcom/sm8550/salamisnd-tplg.bin')
    if sha256(top.read_bytes()).hexdigest() not in (TOPOLOGY, TX_MODE):
        raise RuntimeError('Unexpected topology')
    entries = re.findall(r'^(\d+)-(\d+):\s*Salami TX Test Playback\b', Path('/proc/asound/pcm').read_text(), re.M)
    if [(int(a), int(b)) for a, b in entries] != [(int(card), 3)]:
        raise RuntimeError('No unique test PCM on the voice card')
    return 3


def guard(modem, call, stopped, *, ct_owner=None):
    from gi.repository import Gio, GLib
    bus = Gio.bus_get_sync(Gio.BusType.SYSTEM)
    flags = Gio.DBusCallFlags.NO_AUTO_START
    owner, = bus.call_sync('org.freedesktop.DBus', '/org/freedesktop/DBus', 'org.freedesktop.DBus',
                           'GetNameOwner', GLib.Variant('(s)', (MM,)), None, flags, 500).unpack()

    def get(path, interface, name):
        value, = bus.call_sync(owner, path, 'org.freedesktop.DBus.Properties', 'Get',
                               GLib.Variant('(ss)', (MM + interface, name)), None, flags, 50).unpack()
        return value

    if ct_owner is None:
        if get(call, '.Call', 'Direction') != 1:
            raise RuntimeError('Only an incoming test is allowed')
    elif (owner != ct_owner or get(call, '.Call', 'Direction') != 2 or
          get(call, '.Call', 'Number') != '10000' or
          get(modem, '.Modem.Modem3gpp', 'OperatorCode') != '46011' or
          get(modem, '.Modem.Modem3gpp', 'RegistrationState') != 1):
        raise RuntimeError('Expected an outgoing CT service call on the home network')

    def active():
        return (not stopped() and get(modem, '.Modem.Voice', 'Calls') == [call]
                and get(call, '.Call', 'State') == 4 and not stopped())
    return active


def send(data, write, drain, active, clock=time, report=None):
    # Nonblocking PCM and a fixed wall-clock deadline. No retries on XRUN.
    start = clock.monotonic()
    sent, check_at = 0, start
    finished = None
    checks = longest = 0.0
    try:
        while True:
            now = clock.monotonic()
            if now >= check_at and now < start + 3:
                try:
                    if not active():
                        raise RuntimeError('Call changed during test')
                finally:
                    end = clock.monotonic()
                    checks += end - now
                    longest = max(longest, end - now)
                check_at, now = now + 0.04, end
            if now >= start + 3:
                stage = 'write' if finished is None else 'drain'
                raise TimeoutError(f'Digital test deadline during {stage} at {sent} frames')
            if sent == TOTAL:
                result = drain()
                if result == 0:
                    return sent
            else:
                # Prime a single ring, then limit the lead to its duration.
                # A fast WR_SHMEM acknowledgement need not mean real-time playout.
                frames = min(PERIOD - sent % PERIOD, TOTAL - sent)
                wait = start + (sent + frames - PERIODS * PERIOD) / RATE - now
                if wait > 0:
                    clock.sleep(min(wait, .01))
                    continue
                result = write(data, sent, frames)
                if result > frames:
                    raise RuntimeError('Digital PCM returned excess frames')
                if result > 0:
                    sent += result
                    if sent == TOTAL:
                        finished = clock.monotonic()
                    continue
            if result not in (-errno.EAGAIN, -errno.EINTR, 0):
                raise RuntimeError(f'Digital PCM failed ({result})')
            clock.sleep(0.003)
    finally:
        if report:
            end = clock.monotonic()
            cut = end if finished is None else finished
            report(f'Digital test frames={sent} write={cut-start:.3f}s drain={end-cut:.3f}s '
                   f'checks={checks:.3f}s max_check={longest:.3f}s')


def drain_pcm(lib, pcm):
    # Nonblocking SNDRV_PCM_IOCTL_DRAIN may return -EAGAIN even when the
    # transfer is finishing. Wait for SETUP instead of issuing the ioctl again.
    setup, draining, xrun = 1, 5, 4
    state = lib.snd_pcm_state(pcm)
    if state == setup:
        return 0
    if state == draining:
        return -errno.EAGAIN
    if state == xrun:
        return -errno.EPIPE
    return lib.snd_pcm_drain(pcm)


def play(voice, modem, call, card, *, ct_owner=None, after_prepare=None):
    lib = voice['lib']
    lib.snd_pcm_writei.argtypes = [c.c_void_p, c.c_void_p, c.c_ulong]
    lib.snd_pcm_writei.restype = c.c_long
    for fn in (lib.snd_pcm_drain, lib.snd_pcm_drop, lib.snd_pcm_state):
        fn.argtypes = [c.c_void_p]
        fn.restype = c.c_int
    audio = signal_pcm()
    active = guard(modem, call, lambda: voice['main'].__globals__['stop_requested'], ct_owner=ct_owner)
    target = device(card)
    if not active():
        raise RuntimeError('Call changed before test')
    pcm = voice['open_pcm'](card, target, 0)
    try:
        voice['configure_pcm'](pcm, 2, periods=PERIODS)
        if after_prepare is not None:
            if not active():
                raise RuntimeError('Call changed at test prepare')
            after_prepare()
        params = c.c_void_p()
        invoke = voice['alsa_call']
        invoke('snd_pcm_sw_params_malloc', c.byref(params))
        try:
            invoke('snd_pcm_sw_params_current', pcm, params)
            invoke('snd_pcm_sw_params_set_start_threshold', pcm, params, PERIODS * PERIOD)
            invoke('snd_pcm_sw_params', pcm, params)
        finally:
            lib.snd_pcm_sw_params_free(params)

        def write(data, offset, frames):
            return lib.snd_pcm_writei(pcm, data.buffer_info()[0] + offset * 4, frames)

        started = time.monotonic()
        def report(msg):
            print(f'{msg} pcm_state={lib.snd_pcm_state(pcm)}', flush=True)

        frames = send(audio, write, lambda: drain_pcm(lib, pcm), active, report=report)
        print(f'Digital test drained {frames} frames in {time.monotonic() - started:.3f}s', flush=True)
    finally:
        lib.snd_pcm_drop(pcm)
        lib.snd_pcm_close(pcm)


if __name__ == '__main__':
    helper = runpy.run_path('/usr/lib/salami/voice-audio')

    def attempt(modem, call, card):
        try:
            play(helper, modem, call, card)
        except Exception as exc:
            # Leave both speech directions available until hangup. Do not log call identifiers.
            print(f'Digital test stopped ({type(exc).__name__})', flush=True)

    helper['main'](test_source=attempt)
