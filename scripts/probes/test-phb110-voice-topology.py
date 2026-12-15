#!/usr/bin/env python3
"""Compare the PHB110 one-boot TX path with the COS15 vendor connection lists."""
from collections import Counter
from hashlib import sha256
from pathlib import Path
import re
import runpy
from struct import iter_unpack, pack, unpack_from
import subprocess
import sys
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[2]
DIRECT = (0x41ae, 1, 0x41b0, 4)
TAP = 0x60c1
RATES = (8000, 16000, 32000, 48000)


def acdb_connections(path):
    """Count structurally valid APM_PARAM_ID_MODULE_CONN lists, not selected routes."""
    b = path.read_bytes()
    assert b[:4] == b'ACDB' and unpack_from('<I', b, 8)[0] == len(b) - 12
    pos, pools = 12, []
    while pos < len(b):
        tag, length = unpack_from('<4sI', b, pos)
        pos += 8
        if tag == b'POOL':
            pools.append(b[pos:pos + length])
        pos += length
    assert pos == len(b)
    pool, = pools
    result, pos = Counter(), 0
    while True:
        pos = pool.find(pack('<II', 1, 0x08001004), pos)
        if pos == -1:
            return result
        size, count = unpack_from('<II', pool, pos + 8)
        if size == 4 + 16 * count and pos + 12 + size <= len(pool):
            result.update(iter_unpack('<4I', pool[pos+16:pos+12+size]))
        pos += 4


def check_calibration(path, sg, modules):
    # Layout matches q6apm-vcpm-cal.c. Verify every key-dependent MFC format.
    b = path.read_bytes()[8:]
    length, = unpack_from('<I', b, 8)
    assert unpack_from('<6I', b) == (4, 0x08001163, length, 0, 1, sg)
    assert len(b) == 16 + ((length + 7) & ~7) and not any(b[16 + length:])
    b = b[:16 + length]
    pos, rows = 44, []
    for _ in range(unpack_from('<I', b, 40)[0]):
        size, key, _, n = unpack_from('<4I', b, pos)
        end = pos + size + 4
        pos += 16
        for _ in range(n):
            lut, count = unpack_from('<II', b, pos)
            pos += 8
            records = list(iter_unpack('<II', b[pos:pos + 8*count]))
            rows.append((key, lut, records))
            pos += 8 * count
        assert pos == end
    chunks = []
    for _ in range(4):
        size, = unpack_from('<I', b, pos)
        pos += 4
        chunks.append(b[pos:pos + size])
        pos += size
    assert pos == len(b)
    _, types, values, data = chunks
    formats, gains, mutes, combinations = {}, {}, {}, set()
    for key, lut, records in rows:
        n, = unpack_from('<I', types, key)
        ids = unpack_from(f'<{n}I', types, key + 4)
        assert unpack_from('<II', values, lut) == (n, 1)
        vals = unpack_from(f'<{n}I', values, lut + 8)
        if n == 2:
            assert ids == (0x08001164, 0x08001165)
            combinations.add(vals)
        for offset, persistent in records:
            iid, pid, length, error = unpack_from('<4I', data, offset)
            assert not error and persistent and iid != TAP
            payload = data[offset + 16:offset + 16 + length]
            if pid == 0x08001024 and ids == (0x08001165,):
                rate, = vals
                assert payload == pack('<IHHH', rate, 16, 1, 3)
                formats[iid, rate] = payload
            if pid in (0x08001035, 0x08001036):
                assert not n
                target = gains if pid == 0x08001035 else mutes
                target[iid], = unpack_from('<I', payload)
    assert combinations == {(codec, rate) for codec in range(0x08001168, 0x0800116b) for rate in RATES}
    assert set(formats) == {(iid, rate) for iid in modules for rate in RATES}
    assert gains == ({0x41a7: 8192} if sg == 0x400c else {0x41aa: 8192, 0x455e: 8192})
    assert mutes == ({} if sg == 0x400c else {0x41aa: 0})
    print(f'PASS sg={sg:04x} {len(combinations)} codec/rate pairs, {len(formats)} MFC formats, '
          'static gain unity, no explicit master mute enabled, no tap reference')


def decode(path):
    with TemporaryDirectory() as tmp:
        conf = Path(tmp) / 'decoded.conf'
        subprocess.run(['alsatplg', '-d', path, '-o', conf], check=True)
        return conf.read_text()


def test(fw, candidate, acdb):
    for line in (ROOT / 'config/salami-voice-firmware.sha256').read_text().splitlines():
        digest, name = line.split()
        assert sha256((fw / name).read_bytes()).hexdigest() == digest
    original = fw / 'salamisnd-tplg.bin'
    direct = runpy.run_path(str(ROOT / 'scripts/peripherals/phb110-voice-direct-encoder.py'))['direct']
    b = original.read_bytes()
    assert direct(b) == candidate.read_bytes()
    for bad in (b[:-1], b[:-1] + bytes([b[-1] ^ 1]), candidate.read_bytes()):
        try:
            direct(bad)
        except ValueError:
            continue
        raise AssertionError('unverified topology accepted')

    # Independent semantic check of all decoded widgets, tokens and DAPM routes.
    expected = decode(original)
    expected, n = re.subn(r"^\t'stream5\.tap_enc(?::tuple0)?' \{.*?^\t\}\n", '',
                          expected, flags=re.M | re.S)
    assert n == 3
    expected = re.sub(r"^\t'stream5\.tap_enc:tuple0'\.tuples .*\n", '', expected, flags=re.M)
    expected = expected.replace("\t\t\t'stream5.tap_enc, , stream5.m41ae'\n", '')
    expected = expected.replace('stream5.m41b0, , stream5.tap_enc', 'stream5.m41b0, , stream5.m41ae')
    expected, n = re.subn(r'token207 2(\s+token208 16814\s+token209 )24769\b',
                          r'token207 4\g<1>16816', expected)
    assert n == 1 and 'tap_enc' not in expected and expected == decode(candidate)
    print('PASS alsatplg full diff, only TX encoder -> mailbox changed, unknown input rejected')
    check_calibration(fw / 'salami/vcpm-cal-400c.bin', 0x400c, (0x4197, 0x4198))
    check_calibration(fw / 'salami/vcpm-cal-400d.bin', 0x400d, (0x4288, 0x458b))
    files = sorted(acdb.glob('*/*.acdb'))
    assert len(files) == 7
    for path in files:
        links = acdb_connections(path)
        assert links[DIRECT] and not links[0x41ae, 1, TAP, 2] and not links[TAP, 1, 0x41b0, 4]
        print('PASS', path.name, sha256(path.read_bytes()).hexdigest(),
              f'41ae:1 -> 41b0:4 occurrences={links[DIRECT]} via 60c1=0')


if __name__ == '__main__':
    if len(sys.argv) != 4 or not __debug__:
        sys.exit('Usage: test-phb110-voice-topology.py VOICE_FIRMWARE DIRECT_BIN VENDOR/etc/acdbdata')
    test(*(Path(arg) for arg in sys.argv[1:]))
