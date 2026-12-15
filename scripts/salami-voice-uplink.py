#!/usr/bin/python3 -IB
"""PHB110 voice-router extension. No dialling, answering, audio data or number handling."""
from hashlib import sha256
import os
from pathlib import Path
import runpy
import socket
import struct
import subprocess
import sys
import threading
import time

HERE = Path(__file__).resolve().parent
CODEC = runpy.run_path(str(HERE / 'codec.py'))
RATES = CODEC['RATES']
MM = 'org.freedesktop.ModemManager1'
ALL_STATUS = 0x002e
INFO = struct.Struct('<III')  # QMI call ID, direction, encoder Hz. Local socket only.
EMPTY = (0, 0, 0)
KERNEL = '7.3.5-salami-phosh-adsp-rpmh-trial'
TOPOLOGIES = {
    'd102f7ab7601559a6a0adaa851481e3d12977d1d55b8f39a1629f070814ffad9',  # installed
    '53f18ad3ade03b56710bc0fa0e0eb9609b948476e19a587e58da6067b7de54b7',  # txsrc3
}


def log(msg):
    print('Voice uplink ' + msg, flush=True)


def one_call(raw):
    """Only consume the call-info array. Never decode party attributes."""
    if not raw or len(raw) != 1 + 7 * raw[0]:
        raise ValueError('bad call array')
    live = [(cid, direction, state) for cid, state, _, direction, _, _, _
            in struct.iter_unpack('<7B', raw[1:]) if state != 9]
    if len(live) != 1:
        return None
    cid, direction, state = live[0]
    if not cid or direction not in (1, 2):
        return None
    if state not in ((1, 3, 4, 5) if direction == 1 else (2, 3, 10)):
        return None
    return cid, direction, state


class Session:
    def __init__(self):
        self.call = self.rate = None

    def calls(self, raw):
        current = one_call(raw)
        # A new origination may reuse the ID of the preceding conversation.
        if (not current or not self.call or current[:2] != self.call[:2] or
                (self.call[2] == 3 and current[2] != 3)):
            self.rate = None
        self.call = current

    def speech(self, fields):
        if self.call:
            event = CODEC['decode_speech'](fields, self.call[0])
            if event is not None:
                self.rate = event[1]

    def value(self):
        if self.call and self.call[2] == 3 and self.rate in RATES:
            return self.call[:2] + (self.rate,)
        return EMPTY


class Feed:
    """One private, non-inherited-by-default descriptor pair per routed call."""
    def __init__(self):
        self.lock = threading.Lock()
        self.latest = EMPTY
        self.peer = None
        self.closed = threading.Event()

    def _send(self):
        if self.peer is not None:
            try:
                self.peer.send(INFO.pack(*self.latest))
            except OSError:
                self.peer.close()
                self.peer = None

    def publish(self, value):
        with self.lock:
            if self.latest != value:
                self.latest = value
                self._send()

    def launch(self, owner, path):
        sender, receiver = socket.socketpair(socket.AF_UNIX, socket.SOCK_SEQPACKET)
        with receiver:
            sender.setblocking(False)
            with self.lock:
                if self.peer:
                    self.peer.close()
                self.peer = sender
                self._send()
            args = [sys.executable, '-IB', str(HERE / 'uplink.py'), '--child', str(receiver.fileno()),
                    owner, '--active-call', path, '--until-hangup']
            return subprocess.Popen(args, pass_fds=(receiver.fileno(),))

    def watch(self):
        while not self.closed.is_set():
            try:
                self.listen(runpy.run_path('/usr/lib/salami/check-ims'))
            except Exception as exc:
                self.publish(EMPTY)
                log(f'codec listener unavailable ({type(exc).__name__}), retrying')
                self.closed.wait(10)

    def listen(self, qmi):
        listing = subprocess.check_output(['qrtr-lookup'], text=True, timeout=5)
        endpoint = qmi['qrtr_endpoint'](listing, 9, 0)
        header = qmi['QMI_HEADER']
        session = Session()
        with socket.socket(socket.AF_QIPCRTR, socket.SOCK_DGRAM) as sock:
            qmi['request'](sock, endpoint, 1, 3, CODEC['SUBSCRIBE'])
            log('listening for speech format')
            # Use the same socket for status and codec indications. Request a
            # snapshot on startup and during calls, without polling at idle.
            sequence, next_poll, outstanding = 1, 0, None
            while not self.closed.is_set():
                now = time.monotonic()
                if outstanding is not None and now > outstanding + 4:
                    raise TimeoutError('no voice status')
                if outstanding is None and now >= next_poll:
                    sequence = sequence % 65534 + 1
                    sock.sendto(header.pack(0, sequence, CODEC['GET_ALL'], 0), endpoint)
                    outstanding = now
                    next_poll = float('inf')
                sock.settimeout(1 if session.call or outstanding is not None else 30)
                try:
                    packet, peer = sock.recvfrom(65536)
                except TimeoutError:
                    continue
                if peer != endpoint or len(packet) < header.size:
                    continue
                flags, tid, msg, size = header.unpack_from(packet)
                reply = (flags, tid, msg) == (2, sequence, CODEC['GET_ALL'])
                if not reply and (flags != 4 or msg not in (ALL_STATUS, CODEC['SPEECH'])):
                    continue
                if len(packet) != header.size + size:
                    raise ValueError('short VOICE message')
                fields = qmi['decode_tlvs'](packet[header.size:])
                if reply:
                    outstanding = None
                    if fields.get(2) != bytes(4):
                        raise ValueError('VOICE status rejected')
                    session.calls(fields.get(0x10, b'\0'))
                elif msg == ALL_STATUS:
                    session.calls(fields.get(1))
                else:
                    session.speech(fields)
                self.publish(session.value())
                if session.call is None:
                    next_poll = float('inf')
                elif outstanding is None:
                    next_poll = min(next_poll, time.monotonic() + 1)


def compatible():
    board = Path('/proc/device-tree/model').read_bytes().rstrip(b'\0')
    top = Path('/usr/lib/firmware/qcom/sm8550/salamisnd-tplg.bin')
    return (board == b'OnePlus 11 (salami)' and os.uname().release == KERNEL and
            sha256(Path('/sys/kernel/notes').read_bytes()).hexdigest() ==
            '27ffc4426d6d835b1b5eefed88942f827b15e3239f1eb6652fc42dd916d14395' and
            sha256(top.read_bytes()).hexdigest() in TOPOLOGIES and
            Path('/run/salami-voice-ready').is_file())


def apply(rate):
    if rate not in RATES or Path('/sys/module/salami_voice_format').exists():
        return False
    # This module has no hooks. It sends a single fixed group of four MFC
    # parameters and releases its GPR port before insmod returns.
    result = subprocess.run(['/usr/sbin/insmod', str(HERE / 'format.ko'), f'rate={rate}'],
                            capture_output=True, timeout=3)
    if result.returncode:
        return False
    if subprocess.run(['/usr/sbin/rmmod', 'salami_voice_format'], capture_output=True, timeout=3).returncode:
        log('format applied but module removal failed')
    return True


class Configure:
    def __init__(self, audio, receiver, owner):
        self.audio, self.receiver, self.owner = audio, receiver, owner
        self.bound = self.attempted = self.context = None
        self.pending = EMPTY
        self.receiver.setblocking(False)

    def before(self, modem, call, card):
        self.context = modem, call, card
        self.update(True)

    def check(self, modem, call, direction):
        get = self.audio['call_property']
        return (not self.audio['main'].__globals__['stop_requested'] and
                self.audio['command']('busctl', '--system', '--timeout=1s', 'call',
                                      'org.freedesktop.DBus', '/org/freedesktop/DBus',
                                      'org.freedesktop.DBus', 'GetNameOwner', 's', MM).strip() ==
                f's "{self.owner}"' and
                get(modem, MM + '.Modem.Voice', 'Calls') == [call] and
                get(call, MM + '.Call', 'Direction') == 3 - direction and
                get(call, MM + '.Call', 'State') == 4 and
                not self.audio['main'].__globals__['stop_requested'])

    def update(self, preparing=False):
        if not self.context:
            return
        try:
            while True:
                try:
                    raw = self.receiver.recv(INFO.size + 1)
                except BlockingIOError:
                    break
                if not raw:
                    self.context = None
                    return
                self.pending = INFO.unpack(raw)
            if self.pending == EMPTY:
                if preparing:
                    log('no matched rate yet, leaving the current format untouched')
                return
            cid, direction, rate = self.pending
            if not cid or direction not in (1, 2) or rate not in RATES:
                return
            if self.bound and self.bound != (cid, direction):
                return
            modem, call, card = self.context
            if card != '0' or rate == self.attempted or not self.check(modem, call, direction):
                return
            states = tuple((Path('/proc/asound/card0') / name / 'sub0/status').read_text()
                           .splitlines()[0].split()[-1] for name in ('pcm4p', 'pcm5c'))
            if states != (('PREPARED', 'OPEN') if preparing else ('RUNNING', 'RUNNING')):
                log('unexpected PCM state, keeping original format')
                return
            # A hold, end, or renegotiation during the checks supersedes this event.
            try:
                self.receiver.recv(1, socket.MSG_PEEK)
                return
            except BlockingIOError:
                pass
            self.bound, self.attempted = (cid, direction), rate
            outcome = 'applied' if apply(rate) else 'rejected'
            log(f'{outcome} {rate} Hz mono at {"prepare" if preparing else "runtime"}')
        except Exception as exc:
            log(f'format skipped ({type(exc).__name__})')


def main():
    if sys.argv[1:2] == ['--child']:
        fd, owner = sys.argv[2:4]
        del sys.argv[1:4]
        audio = runpy.run_path(str(HERE / 'audio.py'))
        with socket.socket(fileno=int(fd)) as receiver:
            config = Configure(audio, receiver, owner)
            audio['main'](before_tx_prepare=config.before, on_active=config.update)
        return
    if sys.argv[1:] != ['--all-calls']:
        raise SystemExit('Expected --all-calls')
    try:
        supported = compatible()
    except OSError:
        supported = False
    if not supported:
        log('unmatched kernel or topology, using installed router')
        os.execv('/usr/lib/salami/voice-monitor', ['voice-monitor', '--all-calls'])
    feed = Feed()
    thread = threading.Thread(target=feed.watch, daemon=True)
    thread.start()
    try:
        runpy.run_path(str(HERE / 'monitor.py'))['main'](launch=feed.launch)
    finally:
        feed.closed.set()
        if feed.peer:
            feed.peer.close()


if __name__ == '__main__':
    main()
