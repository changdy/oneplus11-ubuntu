#!/usr/bin/env python3
"""Check COS15 TX voice scheduling against the exact two trial topologies."""
from hashlib import sha256
from pathlib import Path
import re
import runpy
import subprocess
import sys
from tempfile import TemporaryDirectory
from xml.etree import ElementTree

HERE = Path(__file__).resolve().parent
acdb = runpy.run_path(str(HERE / 'test-phb110-voice-drift.py'))
builder = runpy.run_path(str(HERE.parent / 'peripherals/phb110-voice-tx-mode.py'))
words = acdb['words']


def props(blob):
    # Both APM subgraph and container descriptors start with an ID and count.
    count, = words(blob, 0, 1)
    result, at = {}, 4
    for _ in range(count):
        obj, n = words(blob, at, 2)
        assert obj not in result
        result[obj] = {}
        at += 8
        for _ in range(n):
            pid, size = words(blob, at, 2)
            assert pid not in result[obj] and size % 4 == 0
            result[obj][pid] = words(blob, at + 8, size // 4)
            at += 8 + size
    assert at == len(blob)
    return result


def check_stock(etc):
    xml = ElementTree.parse(etc / 'usecaseKvManager.xml')
    # Use the same VOICEMMODE1 stream as the TX control link comparison.
    base = acdb['handset'](etc)
    options = {}
    for device in ('HANDSET', 'SPEAKER'):
        nodes = xml.findall(f".//devicepp[@id='PAL_DEVICE_IN_{device}_MIC']"
                            "/keys_and_values[@StreamType='PAL_STREAM_VOICE_CALL']")
        for node in nodes:
            config = device, node.get('CustomConfig', 'default')
            kv = {int(e.get('key'), 16): int(e.get('value'), 16) for e in node.findall('graph_kv')}
            assert config not in options and set(kv) == {0xa3000000, 0xad000000}
            options[config] = base | kv
    assert len(options) == 12
    paths = sorted((etc / 'acdbdata').glob('*/*.acdb'))
    assert len(paths) == 7
    for path in paths:
        data = path.read_bytes()
        db = acdb['chunks'](data)
        matched = set()
        for config, keys in options.items():
            params = acdb['graph_parameters'](db, keys)
            if not params:
                continue
            assert len(params) == 3 and 0xb000003f in params
            positions = set()
            for group, table in params.items():
                graph = props(table[1, 0x08001001])
                assert set(graph) == {group}
                sg = graph[group]
                assert sg[0x0800100f] == (1,)  # TX
                if group in (0xb0000039, 0xb0000003):
                    assert sg[0x0800100e] == (2,) and sg[0x08001010] == (0xffffffff,)
                    continue
                assert sg[0x08001010] == (3,) and sg[0x0800100e] == (1,)
                assert sg[0x080010cc] == (0xffffffff,)
                for c in props(table[1, 0x08001000]).values():
                    if c[0x08001011] == (1, 0x0b001000):  # split container
                        pos, = c[0x08001012]
                        assert pos == (1 if group == 0xb000003f else 3)
                        positions.add(pos)
            assert positions == {1, 3}
            matched.add(config)
        assert options.keys() - matched == {('HANDSET', 'quad-mic')}
        print('PASS', path.name, sha256(data).hexdigest(), len(matched), 'matched TX profiles, mode 1')
    print('PASS 77 matched profiles, handset quad-mic absent on all seven, hardware endpoint mode 2')


def decode(path):
    with TemporaryDirectory() as tmp:
        dest = Path(tmp) / 'decoded.conf'
        subprocess.run(['alsatplg', '-d', path, '-o', dest], check=True)
        return dest.read_text()


def check_pair(original, trial):
    raw, new = original.read_bytes(), trial.read_bytes()
    assert builder['convert'](raw) == new
    assert len(raw) == len(new) == 43584
    assert [(a, b) for a, b in zip(raw, new) if a != b] == [(2, 1)] * 40
    for bad in (raw[1:], raw[:-1] + bytes([raw[-1] ^ 1]), new):
        try:
            builder['convert'](bad)
        except ValueError:
            continue
        raise AssertionError('corrupt or already modified input accepted')
    before, after = decode(original), decode(trial)
    # Normalize only exact token 3 declarations for the two TX groups.
    def replace(m):
        body = m[0]
        fields = {int(k): int(v) for k, v in re.findall(r'token(\d+) (\d+)', body)}
        if fields.get(1) != 5:
            return body
        assert fields[2] in (0x400c, 0x400d)
        assert (fields[3], fields[4], fields[5]) == (2, 1, 3)
        return re.sub(r'\btoken3 2\b', 'token3 1', body)
    assert re.sub(r"'[^']+:tuple0' \{.+?\n\t\}", replace, before, flags=re.S) == after
    print('PASS 40 mode declarations only, unchanged audio ports, test PCM, RX and microphone endpoint')


if __name__ == '__main__':
    if len(sys.argv) != 4 or not __debug__:
        sys.exit('Usage: test-phb110-voice-tx-mode.py VENDOR_ETC TXSRC3_TPLG MODE_TPLG')
    check_stock(Path(sys.argv[1]))
    check_pair(*map(Path, sys.argv[2:]))
