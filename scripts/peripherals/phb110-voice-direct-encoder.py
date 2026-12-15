#!/usr/bin/env python3
"""One controlled TX change in the pinned Salami topology, for a one-boot trial."""
from hashlib import sha256
from pathlib import Path
from struct import Struct, pack, pack_into, unpack_from
import sys

BASE = 'd102f7ab7601559a6a0adaa851481e3d12977d1d55b8f39a1629f070814ffad9'
HEADER = Struct('<9I')  # Linux include/uapi/sound/asoc.h, topology ABI 5
EDGE = Struct('<44s44s44s')
ENC, TAP, BOX = b'stream5.m41ae', b'stream5.tap_enc', b'stream5.m41b0'


def require(ok):
    if not ok:
        raise ValueError('unexpected Salami voice topology')


def widgets(payload):
    # Only these three adjacent, control-free widgets in the verified blob.
    start = payload.index(ENC + b'\0') - 8
    pos = start
    for name, kind, iid, module, dst, port in (
        (ENC, 22, 0x41ae, 0x07001008, 0x60c1, 2),
        (TAP, 16, 0x60c1, 0x0700101a, 0x41b0, 4),
        (BOX, 12, 0x41b0, 0x07001056, 0, 4),
    ):
        require(unpack_from('<II44s', payload, pos) == (132, kind, name.ljust(44, b'\0')))
        count, size = unpack_from('<II', payload, pos + 124)
        require(not count)
        offsets = {}
        end = pos + 132 + size
        cursor = pos + 132
        while cursor < end:
            length, typ, n = unpack_from('<III', payload, cursor)
            require(typ == 4 and length == 12 + 8 * n and cursor + length <= end)
            for at in range(cursor + 12, cursor + length, 8):
                key, = unpack_from('<I', payload, at)
                require(key not in offsets)
                offsets[key] = at + 4
            cursor += length
        tokens = {k: unpack_from('<I', payload, v)[0] for k, v in offsets.items()}
        require([tokens[k] for k in (1, 2, 200, 201, 206, 207, 208, 209)]
                == [5, 0x400d, module, iid, 1, port, iid, dst])
        if name == ENC:
            pack_into('<I', payload, offsets[207], 4)
            pack_into('<I', payload, offsets[209], 0x41b0)
        if name == TAP:
            remove = slice(pos, end)
        pos = end
    del payload[remove]


def direct(blob):
    require(sha256(blob).hexdigest() == BASE)
    out, offset, changed = bytearray(), 0, []
    while offset < len(blob):
        fields = list(HEADER.unpack_from(blob, offset))
        magic, abi, _, typ, hlen, _, length, index, count = fields
        require(magic == 0x41536f43 and abi == 5 and hlen == HEADER.size)
        payload = bytearray(blob[offset + hlen:offset + hlen + length])
        require(len(payload) == length)
        offset += hlen + length
        if typ == 8:
            require(unpack_from('<II', payload, 8) == (72, 75))
            pack_into('<II', payload, 8, 71, 74)
            changed.append('manifest')
        elif typ == 5 and index == 1:
            widgets(payload)
            fields[8] -= 1
            changed.append('widgets')
        elif typ == 4 and index == 1:
            require(length == count * EDGE.size)
            old = EDGE.pack(TAP, b'', ENC) + EDGE.pack(BOX, b'', TAP)
            require(payload.count(old) == 1)
            payload = payload.replace(old, EDGE.pack(BOX, b'', ENC))
            fields[8] -= 1
            changed.append('routes')
        fields[6] = len(payload)
        out.extend(HEADER.pack(*fields))
        out.extend(payload)
    require(changed == ['manifest', 'widgets', 'routes'] and TAP not in out)
    require(pack('<II', 209, 0x60c1) not in out)
    return bytes(out)


if __name__ == '__main__':
    if len(sys.argv) != 3:
        sys.exit('Usage: phb110-voice-direct-encoder.py ORIGINAL NEW_FILE')
    data = direct(Path(sys.argv[1]).read_bytes())
    with Path(sys.argv[2]).open('xb') as f:
        f.write(data)
    print('PHB110 TX 41ae:1 -> 41b0:4', len(data), sha256(data).hexdigest())
