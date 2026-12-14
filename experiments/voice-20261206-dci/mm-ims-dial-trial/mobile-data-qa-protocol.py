"""Emulate IMSS datagrams while retaining the verified IMS probe's framing in QEMU."""

from pathlib import Path
import runpy
import socket
import struct


probe = runpy.run_path('/run/salami-dial-qa/check-ims.verified')
qrtr_endpoint = probe['qrtr_endpoint']
request = probe['request']
header = struct.Struct('<BHHH')
tlv_header = struct.Struct('<BH')
endpoint = (0, 708)
state = Path('/run/salami-dial-qa/ims-data-state')
changes = Path('/run/salami-dial-qa/ims-data-changes')
fail = Path('/run/salami-dial-qa/ims-data-fail-readback')


class SimulatedImss:
    def __init__(self, family, kind):
        assert (family, kind) == (socket.AF_QIPCRTR, socket.SOCK_DGRAM)
        self.bound = False
        self.pending = None

    def __enter__(self):
        return self

    def __exit__(self, *_):
        pass

    def settimeout(self, seconds):
        assert seconds > 0

    def sendto(self, data, peer):
        assert peer == endpoint and self.pending is None
        flags, transaction, message, length = header.unpack_from(data)
        payload = data[header.size:]
        assert flags == 0 and length == len(payload)
        response = b'\x02\x04\0\0\0\0\0'
        if message == 0x98:
            assert not self.bound and payload == bytes.fromhex('01 04 00 00 00 00 00')
            self.bound = True
        else:
            assert self.bound
            if message == 0x8f:
                assert len(payload) == 4 and payload[:3] == bytes.fromhex('12 01 00')
                assert payload[3] in (0, 1)
                state.write_text(str(payload[3]), encoding='ascii')
                with changes.open('a', encoding='ascii') as trace:
                    trace.write(f'{payload[3]}\n')
            else:
                assert message == 0x90 and not payload
                setting = state.read_text(encoding='ascii')
                if setting:
                    response += tlv_header.pack(0x13, 1) + bytes((int(setting),))
                for tag in (0x19, 0x11, 0x1b):
                    response += tlv_header.pack(tag, 1) + (b'\0' if fail.exists() and setting == '1' else b'\x01')
        self.pending = header.pack(2, transaction, message, len(response)) + response

    def recvfrom(self, _):
        assert self.pending is not None
        reply, self.pending = self.pending, None
        return reply, endpoint


socket.socket = SimulatedImss
