#!/usr/bin/env python3
"""Build an additional PHB110 digital test source without changing any existing stream."""
from hashlib import sha256
from pathlib import Path
from struct import Struct, pack_into, unpack_from
import sys

BASE = 'd102f7ab7601559a6a0adaa851481e3d12977d1d55b8f39a1629f070814ffad9'
HEADER = Struct('<9I')
EDGE = Struct('<44s44s44s')
PCM = b'Salami TX Test Playback'
# ABI v5 snd_soc_tplg_pcm.caps[SNDRV_PCM_STREAM_PLAYBACK].rates
PLAYBACK_RATES = 692 + 56
RATE_48000 = 1 << 7  # SNDRV_PCM_RATE_48000
SOURCE = (
    (b'wrsh_ep1', 0x07001000, 0x458e, 0x4590),
    (b'pcm_decoder1', 0x07001005, 0x4590, 0x4591),
    (b'pcm_converter1', 0x07001003, 0x4591, 0x458b),
)


def check(ok):
    if not ok:
        raise ValueError('unexpected topology for PHB110 test source')


def blocks(blob):
    pos = 0
    while pos < len(blob):
        h = list(HEADER.unpack_from(blob, pos))
        check(h[0] == 0x41536f43 and h[1] == 5 and h[4] == HEADER.size)
        pos += HEADER.size
        payload = blob[pos:pos+h[6]]
        check(len(payload) == h[6])
        pos += h[6]
        yield h, payload


def widget(original, index):
    # Keep the existing WR_SHMEM, PCM decoder and interleave formats. Only
    # the DSP connection (not a DAPM hardware path) crosses into the TX graph.
    name, module, iid, dest = SOURCE[index]
    start = original.index(b'stream0.' + name + b'\0') - 8
    controls, size = unpack_from('<II', original, start + 124)
    check(controls == 0 and unpack_from('<I', original, start)[0] == 132)
    w = bytearray(original[start:start + 132 + size])
    pack_into('<44s44s', w, 8, b'stream3.' + name, b'' if index else PCM)
    pos, tokens = 132, {}
    while pos < len(w):
        length, typ, n = unpack_from('<3I', w, pos)
        check(typ == 4 and length == 12 + 8*n and pos + length <= len(w))
        for at in range(pos + 12, pos + length, 8):
            key, = unpack_from('<I', w, at)
            check(key not in tokens)
            tokens[key] = at + 4
        pos += length
    old = {k: unpack_from('<I', w, at)[0] for k, at in tokens.items()}
    check([old[k] for k in (1, 2, 100, 200, 201, 206, 207, 208, 209)] ==
          [0, 0x4001, 0x4001, module, 0x6001 + index, 1, 2, 0x6001 + index, 0x6002 + index])
    for key, value in {1: 3, 2: 0x4004, 100: 0x4004, 201: iid, 208: iid, 209: dest}.items():
        pack_into('<I', w, tokens[key], value)
    return bytes(w)


def source(blob):
    check(sha256(blob).hexdigest() == BASE)
    output, changed = bytearray(), []
    for h, original in blocks(blob):
        typ, index = h[3], h[7]
        data = bytearray(original)
        if typ == 8:
            check(unpack_from('<III', data, 8) == (72, 75, 5))
            pack_into('<III', data, 8, 75, 77, 6)
            changed.append('manifest')
        if (typ, index) == (5, 1):
            for i in range(len(SOURCE)):
                data.extend(widget(original, i))
            h[8] += len(SOURCE)
            changed.append('widgets')
        if (typ, index) == (4, 1):
            for prev, nxt in zip(SOURCE, SOURCE[1:]):
                data.extend(EDGE.pack(b'stream3.' + nxt[0], b'', b'stream3.' + prev[0]))
            h[8] += 2
            changed.append('routes')
        h[6] = len(data)
        output.extend(HEADER.pack(*h))
        output.extend(data)
        if (typ, index) == (7, 0):
            # Same 48 kHz stereo S16_LE capabilities, its own PCM and DAI.
            check(len(data) == 912 and unpack_from('<5I', data, 92) == (0, 0, 1, 0, 0))
            old_name = b'MultiMedia1 Playback'.ljust(44, b'\0')
            check(data.count(old_name) == 3)
            data = data.replace(old_name, PCM.ljust(44, b'\0'))
            pack_into('<II', data, 92, 3, 3)
            # The original dynamic DPCM front end only sets min/max. The
            # standalone test link also intersects rate masks at PCM open.
            check(unpack_from('<5I', data, PLAYBACK_RATES) == (0, 48000, 48000, 2, 2))
            pack_into('<I', data, PLAYBACK_RATES, RATE_48000)
            h[7] = 3
            output.extend(HEADER.pack(*h))
            output.extend(data)
            changed.append('pcm')
    check(changed == ['manifest', 'widgets', 'pcm', 'routes'])
    return bytes(output)


if __name__ == '__main__':
    if len(sys.argv) != 3:
        sys.exit('Usage: phb110-voice-test-source.py ORIGINAL NEW_FILE')
    result = source(Path(sys.argv[1]).read_bytes())
    with Path(sys.argv[2]).open('xb') as f:
        f.write(result)
    print('PHB110 digital TX test', len(result), sha256(result).hexdigest())
