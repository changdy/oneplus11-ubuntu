#!/usr/bin/python3
"""Exercise the monitor with local children, a private lock and simulated D-Bus replies."""
from contextlib import contextmanager
import os
from pathlib import Path
import runpy
import signal
import subprocess
import sys
from tempfile import TemporaryDirectory
from unittest.mock import Mock, patch

if not __debug__ or len(sys.argv) not in (1, 2):
    sys.exit('Usage: test-salami-voice-retry.py [EXTRACTED_UPLINK_DIR]')
if len(sys.argv) == 2:
    root = Path(sys.argv[1])
    audio, monitor = root / 'audio.py', root / 'monitor.py'
else:
    root = Path(__file__).resolve().parents[1]
    audio, monitor = root / 'salami-voice-audio.py', root / 'observe-salami-outgoing-call.py'
lock_audio = runpy.run_path(str(audio))['lock_audio']
app = runpy.run_path(str(monitor))
Observer, GLib = app['Observer'], app['GLib']
CALL = app['ROOT'] + '/Call/1'
OTHER = app['ROOT'] + '/Call/2'
OWNER = ':1.5'
BUSY = os.EX_TEMPFAIL


class Bus:
    owner = OWNER
    fail = None
    next_owner = None
    signal_subscribe = Mock(return_value=1)
    signal_unsubscribe = Mock()

    def __init__(self):
        self.calls = {CALL: 4}

    def call_sync(self, owner, path, interface, method, *args):
        if self.fail in (method, path):
            raise GLib.Error('simulated read failure')
        if method == 'GetNameOwner':
            result = self.owner
            if self.next_owner:
                self.owner = self.next_owner
        elif method == 'GetManagedObjects':
            result = {'modem': {app['VOICE']: {'Calls': list(self.calls)}}}
        else:
            assert method == 'Get'
            result = self.calls[path]
        return Mock(unpack=lambda: (result,))


@contextmanager
def monitor_call(*results):
    bus = Bus()
    clock = Mock()
    clock.monotonic.return_value = 0
    commands = iter(results)
    launches = []

    def launch(owner, path):
        assert (owner, path) == (bus.owner, CALL)
        if launches:
            assert launches[-1].returncode is not None
        status = next(commands)
        if status is None:
            child = subprocess.Popen([sys.executable, '-c', 'import time; time.sleep(30)'])
        else:
            child = subprocess.Popen([sys.executable, '-c', f'raise SystemExit({status})'])
            # Leave a zombie until the monitor polls it.
            os.waitid(os.P_PID, child.pid, os.WEXITED | os.WNOWAIT)
        launches.append(child)
        return child

    with patch.dict(Observer.watch_audio.__globals__, time=clock, log=Mock()), \
            patch.object(GLib, 'timeout_add', return_value=17) as watch, \
            patch.object(GLib, 'source_remove') as remove:
        observer = Observer(bus, all_calls=True, launch=launch)
        try:
            observer.start()
            watch.assert_called_once_with(500, observer.watch_audio)
            yield observer, bus, launches, clock.monotonic
        finally:
            observer.close()
            remove.assert_called_once_with(17)
            assert all(p.returncode is not None for p in launches)


with TemporaryDirectory() as tmp:
    def local_file(path):
        return Path(tmp) / Path(path).name

    with patch.dict(lock_audio.__globals__, Path=local_file), lock_audio():
        for automatic in (True, False):
            try:
                with lock_audio(retry_busy=automatic):
                    raise AssertionError('mixer used without exclusivity')
            except SystemExit as exc:
                assert automatic and exc.code == BUSY
            except RuntimeError:
                assert not automatic
    print('PASS real lock contention, EX_TEMPFAIL only on automatic preflight')

    ready = local_file('/run/salami-voice-ready')
    disabled = local_file('/etc/salami-voice-disabled')
    inventory = local_file('/proc/asound/pcm')
    pcms = '00-04: MultiMedia5 Playback\n00-05: MultiMedia6 Capture\n'
    inventory.write_text(pcms)
    ready.touch()
    with patch.dict(Observer.watch_audio.__globals__, Path=local_file):
        with monitor_call(BUSY, BUSY, None) as (o, bus, launched, now):
            assert o.watch_audio() and o.child is None and launched[0].returncode == BUSY
            now.return_value = 0.9
            o.scan_modems(OWNER)
            assert o.watch_audio() and len(launched) == 1
            now.return_value = 1
            o.watch_audio()
            o.scan_modems(OWNER)
            now.return_value = 2.9
            o.watch_audio()
            assert len(launched) == 2 and o.child is None
            now.return_value = 3
            o.watch_audio()
            o.scan_modems(OWNER)
            assert len(launched) == 3 and o.child.poll() is None
            bus.calls.clear()
            o.scan_modems(OWNER)
            assert launched[-1].returncode == -signal.SIGTERM and o.selected is None
        print('PASS timer without new signals, 1s/2s delay, no overlap, hangup and timer removal')

        for status in (0, 1, BUSY):
            with monitor_call(status, status, status) as (o, bus, launched, now):
                for second in range(12):
                    now.return_value = second
                    o.scan_modems(OWNER)
                    o.watch_audio()
                assert len(launched) == (3 if status == BUSY else 1) and o.child is None
                if status:
                    bus.calls[CALL] = 5
                    o.scan_modems(OWNER)
                    bus.calls[CALL] = 4
                    o.scan_modems(OWNER)
                    assert o.child is None
        with monitor_call(None) as (o, bus, launched, now):
            launched[0].terminate()
            os.waitid(os.P_PID, launched[0].pid, os.WEXITED | os.WNOWAIT)
            o.watch_audio()
            assert o.child is None and o.retry_at is None and o.selected in o.blocked
        print('PASS bounded attempts, no retry after success, unknown exit or signal, hold/resume after failure')

        for cause in ('owner', 'owner-race', 'hold', 'another', 'ambiguous', 'end', 'event',
                      'unreadable', 'GetManagedObjects', 'GetNameOwner', 'disabled', 'pcm', 'unready'):
            with monitor_call(BUSY) as (o, bus, launched, now):
                o.scan_modems(OWNER)
                assert o.retry_at == 1 and o.child is None
                if cause == 'owner':
                    bus.owner = ':1.6'
                elif cause == 'owner-race':
                    bus.next_owner = ':1.6'
                elif cause == 'hold':
                    bus.calls[CALL] = 5
                elif cause == 'another':
                    bus.calls = {OTHER: 4}
                elif cause == 'ambiguous':
                    bus.calls[OTHER] = 4
                elif cause in ('end', 'event'):
                    bus.calls.clear()
                    if cause == 'event':
                        o.scan_modems(OWNER)
                elif cause == 'unreadable':
                    bus.calls[OTHER] = 4
                    bus.fail = OTHER
                elif cause == 'disabled':
                    disabled.touch()
                elif cause == 'unready':
                    ready.unlink()
                elif cause == 'pcm':
                    inventory.write_text('00-04: MultiMedia5 Playback\n')
                else:
                    bus.fail = cause
                now.return_value = 2
                o.watch_audio()
                assert len(launched) == 1 and o.retry_at is None
                disabled.unlink(missing_ok=True)
                ready.touch()
                inventory.write_text(pcms)
        print('PASS 13 cancellation cases including owner race, read errors, ambiguous calls and missing PCMs')
