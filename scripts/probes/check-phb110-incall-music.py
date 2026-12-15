#!/usr/bin/env python3
"""Trace COS15 in-call playback to the TX mixer, offline. No audio or device I/O."""
from hashlib import sha256
from pathlib import Path
import re
from struct import unpack_from
import subprocess
import sys
from tempfile import TemporaryDirectory
from xml.etree import ElementTree

MUSIC = {0xa1000000: 0xa1000013}


def words(blob, offset, n):
    return unpack_from(f'<{n}I', blob, offset)


def music_parameters(db):
    # Resolve graph keys -> lookup row -> subgraph property list -> SPF params.
    assert db[:4] == b'ACDB' and words(db, 8, 1) == (len(db) - 12,)
    chunks, offset = {}, 12
    while offset < len(db):
        tag, length = unpack_from('<4sI', db, offset)
        offset += 8
        chunks[tag] = db[offset:offset + length]
        offset += length
    assert offset == len(db)
    tags, lookup, pool = (chunks[k] for k in (b'GKVT', b'GKVL', b'POOL'))
    matches, cursor = [], 4
    for _ in range(words(tags, 0, 1)[0]):
        count, rows = words(tags, cursor, 2)
        cursor += 8
        for _ in range(rows):
            *ids, at = words(tags, cursor, count + 1)
            cursor += 4 * (count + 1)
            if set(ids) != MUSIC.keys():
                continue
            n, length = words(lookup, at, 2)
            assert n == count
            at += 8
            for _ in range(length):
                *values, _, properties = words(lookup, at, n + 2)
                at += 4 * (n + 2)
                if dict(zip(ids, values)) == MUSIC:
                    matches.append(properties)
    pos, = matches
    _, nsg, sg, length, driver = words(pool, pos, 5)
    assert (nsg, sg) == (1, 0xb00000d6)
    cursor = pos + 20 + driver
    size, = words(pool, cursor, 1)
    cursor += 4
    end = cursor + size
    assert end <= pos + 16 + length <= len(pool)
    result = {}
    while cursor < end:
        iid, pid, nbytes = words(pool, cursor, 3)
        cursor += 12
        assert iid == 1 and pid not in result and not nbytes % 4
        result[pid] = words(pool, cursor, nbytes // 4)
        cursor += (nbytes + 7) & ~7
    assert cursor == end
    return result


def trace(etc, topology):
    for path in [etc / 'audio_policy_configuration.xml',
                 *sorted((etc / 'audio').glob('sku_kalama*/audio_policy_configuration.xml'))]:
        root = ElementTree.parse(path)
        port, = root.findall(".//mixPort[@name='incall_music_uplink']")
        profile, = port.findall('profile')
        assert port.get('role') == 'source' and port.get('flags') == 'AUDIO_OUTPUT_FLAG_INCALL_MUSIC'
        assert profile.get('format') == 'AUDIO_FORMAT_PCM_16_BIT'
        assert profile.get('channelMasks') == 'AUDIO_CHANNEL_OUT_STEREO'
        assert profile.get('samplingRates').split() == ['8000', '16000', '48000']
        assert any('incall_music_uplink' in r.get('sources').split(',')
                   for r in root.findall(".//route[@sink='Telephony Tx']"))
        print('PASS', path.relative_to(etc), sha256(path.read_bytes()).hexdigest(), 'Telephony Tx')
    kv = etc / 'usecaseKvManager.xml'
    stream, = ElementTree.parse(kv).findall(".//stream[@type='PAL_STREAM_VOICE_CALL_MUSIC']")
    assert {int(t.get('key'), 16): int(t.get('value'), 16) for t in stream.iter('graph_kv')} == MUSIC
    print('PASS', kv.name, sha256(kv.read_bytes()).hexdigest(), 'PAL_STREAM_VOICE_CALL_MUSIC')
    files = sorted(etc.glob('acdbdata/*/*.acdb'))
    assert len(files) == 7
    for path in files:
        params = music_parameters(path.read_bytes())
        modules = params[0x08001002]
        assert modules[4:6] == (0x07001000, 0x458e)  # WR_SHARED_MEM_EP
        count, *conn = params[0x08001004]
        assert len(conn) == count * 4
        edges = [tuple(conn[i:i + 4]) for i in range(0, len(conn), 4)]
        reachable = {0x458e}
        for _ in range(count):
            reachable.update(dst for src, _, dst, _ in edges if src in reachable)
        (src, port, _, _), = [link for link in edges if link[2:] == (0x458b, 2)]
        assert 0x458b in reachable and src in reachable
        print(f'PASS {path.name} b00000d6 WR 458e -> ... -> {src:04x}:{port} -> 458b:2')

    assert sha256(topology.read_bytes()).hexdigest() == 'd102f7ab7601559a6a0adaa851481e3d12977d1d55b8f39a1629f070814ffad9'
    with TemporaryDirectory() as tmp:
        decoded = Path(tmp) / 'topology.conf'
        subprocess.run(['alsatplg', '-d', topology, '-o', decoded], check=True)
        source = decoded.read_text()
    ids, links = set(), set()
    for body in re.findall(r"'[^']+:tuple0' \{(.+?)\n\t\}", source, re.S):
        w = {int(k): int(v) for k, v in re.findall(r'token(\d+) (\d+)', body)}
        if 201 not in w:
            continue
        ids.add(w[201])
        # snd_ar_tokens.h has an extra SRC_INSTANCE_ID at 208 for link 0.
        if w.get(209):
            links.add((w[201], w[206], w[209], w[207]))
        for k in range(210, 231, 3):
            if w.get(k + 2):
                links.add((w[201], w[k], w[k + 2], w[k + 1]))
    assert 0x458e not in ids and all(dst != 0x458b for _, _, dst, _ in links)
    assert {(0x455e, 1, 0x458c, 2), (0x458b, 1, 0x458c, 4),
            (0x458c, 1, 0x458d, 2), (0x458c, 3, 0x458d, 4)} <= links
    print('PASS Linux TX mic branch 455e -> 458c:2, secondary branch 458b -> 458c:4')
    print('PASS no WR 458e or static source into 458b in pinned Linux topology')


if __name__ == '__main__':
    if len(sys.argv) != 3 or not __debug__:
        sys.exit('Usage: check-phb110-incall-music.py VENDOR/etc SALAMISND_TPLG_BIN')
    trace(Path(sys.argv[1]), Path(sys.argv[2]))
