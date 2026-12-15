#!/usr/bin/env python3
"""Exercise the actual packaged listener, socket and TX callbacks without a modem."""
from pathlib import Path
import runpy
import socket
import struct
import sys
from unittest.mock import Mock, patch

if len(sys.argv) != 2 or not __debug__:
    sys.exit('Usage: test-salami-voice-uplink.py EXTRACTED_UPLINK_DIR')
root = Path(sys.argv[1])
app = runpy.run_path(str(root / 'uplink.py'))
Session, Feed, Configure = (app[k] for k in ('Session', 'Feed', 'Configure'))
info = app['INFO']
header = struct.Struct('<BHHH')


def calls(cid, state, direction=1):
    return bytes([1, cid, state, 2, direction, 4, 0, 0])


def speech(cid, hz):
    return {0x13: bytes([cid]), 0x12: struct.pack('<I', hz), 0x11: struct.pack('<I', 7)}


def replay():
    s = Session()
    for d, ringing in ((1, 5), (2, 2)):
        s.speech(speech(1, 32000))
        s.calls(calls(1, ringing, d))
        s.speech(speech(1, 8000))
        assert s.value() == app['EMPTY']
        s.calls(calls(1, 3, d))
        assert s.value() == (1, d, 8000)
        s.speech(speech(2, 16000))
        assert s.value() == (1, d, 8000)
        s.speech(speech(1, 16000))
        assert s.value() == (1, d, 16000)
        s.speech(speech(1, 44100))
        assert s.value() == app['EMPTY']
        for end in (calls(1, 6, d), calls(1, 9, d), calls(2, 3, d), calls(1, ringing, d),
                    b'\0', b'\2' + calls(1, 3, d)[1:] + calls(2, 7, d)[1:]):
            s.calls(calls(1, 3, d))
            s.speech(speech(1, 8000))
            s.calls(end)
            s.calls(calls(1, 3, d))
            assert s.value() == app['EMPTY']
        s.calls(b'\0')
    for invalid in (b'', b'\1', b'\0\0', calls(1, 3)[:-1]):
        try:
            s.calls(invalid)
        except ValueError:
            continue
        raise AssertionError('malformed status accepted')
    print('PASS QMI direction, live rate changes, holds, multiple calls, termination and ID reuse')


def wire():
    f = Feed()
    result = []
    endpoint = (0, 101)
    fake = Mock()

    def packet(flags, tid, msg, fields):
        body = b''.join(struct.pack('<BH', tag, len(data)) + data for tag, data in fields.items())
        return header.pack(flags, tid, msg, len(body)) + body, endpoint

    stream = iter([packet(2, 2, 0x2f, {2: bytes(4)}),
                   packet(4, 0, 0x2e, {1: calls(4, 2, 2)}),
                   packet(4, 0, 0x53, speech(4, 16000)),
                   packet(4, 0, 0x2e, {1: calls(4, 3, 2)}),
                   packet(4, 0, 0x53, speech(4, 8000)),
                   packet(4, 0, 0x2e, {1: calls(4, 9, 2)})])

    def recv(size):
        try:
            return next(stream)
        except StopIteration:
            f.closed.set()
            raise TimeoutError

    def decode(buf):
        out = {}
        while buf:
            tag, n = struct.unpack_from('<BH', buf)
            out[tag], buf = buf[3:3+n], buf[3+n:]
        return out

    fake.recvfrom.side_effect = recv
    qmi = dict(request=Mock(), QMI_HEADER=header, qrtr_endpoint=lambda *a: endpoint, decode_tlvs=decode)
    f.publish = result.append
    with patch.object(socket, 'socket') as make, patch('subprocess.check_output', return_value=''):
        make.return_value.__enter__.return_value = fake
        f.listen(qmi)
    qmi['request'].assert_called_once_with(fake, endpoint, 1, 3, bytes.fromhex('1301000115010001'))
    assert result == [app['EMPTY']] * 3 + [(4, 2, 16000), (4, 2, 8000), app['EMPTY']]
    print('PASS subscribed socket, idle snapshot, incoming codec before conversation, update and release')


def channel():
    feed = Feed()
    for direction in (1, 2):
        feed.publish((7, direction, 16000))
        received = []

        def fake_launch(args, pass_fds):
            assert args[-3:] == ['--active-call', '/active', '--until-hangup']
            fd, = pass_fds
            received.append(socket.fromfd(fd, socket.AF_UNIX, socket.SOCK_SEQPACKET))

        with patch('subprocess.Popen', side_effect=fake_launch):
            feed.launch(':1.4', '/active')
        with received[0] as sock:
            def main():
                pass
            main.__globals__['stop_requested'] = False
            props = {'Calls': ['/active'], 'State': 4, 'Direction': 3 - direction}
            audio = dict(command=Mock(return_value='s ":1.4"\n'), main=main,
                         call_property=lambda *args: props[args[-1]])
            cfg = Configure(audio, sock, ':1.4')
            states = {'pcm4p': 'PREPARED', 'pcm5c': 'OPEN'}
            apply = Mock(return_value=True)

            def pcm(path):
                return 'state: ' + states[path.parts[-3]]
            with patch.dict(cfg.update.__globals__, apply=apply), patch.object(Path, 'read_text', pcm):
                cfg.before('/modem', '/active', '0')
                apply.assert_called_once_with(16000)
                states.update(pcm4p='RUNNING', pcm5c='RUNNING')
                cfg.update()
                feed.publish((7, direction, 8000))
                cfg.update()
                assert apply.call_count == 2 and apply.call_args.args == (8000,)
                for k, val in (('Calls', []), ('State', 5), ('Direction', direction)):
                    with patch.dict(props, {k: val}):
                        feed.publish((7, direction, 16000))
                        cfg.update()
                audio['command'].return_value = 's ":1.5"\n'
                cfg.update()
                audio['command'].return_value = 's ":1.4"\n'
                feed.publish((9, direction, 32000))
                cfg.update()
                feed.publish((7, direction, 16000))
                feed.publish(app['EMPTY'])
                cfg.update()
                feed.publish((7, direction, 16000))
                main.__globals__['stop_requested'] = True
                cfg.update()
                assert apply.call_count == 2
    feed.peer.close()
    print('PASS real private socket, before TX, changed rate, wrong owner, call, direction and stop')


replay()
wire()
channel()
