#!/usr/bin/env python3
"""Compare the trial's TX control packet with the exact handset voice keys in COS15."""
from hashlib import sha256
from pathlib import Path
import re
from struct import pack, unpack_from
import subprocess
import sys
from tempfile import TemporaryDirectory
from xml.etree import ElementTree


def words(blob, pos, count):
    return unpack_from(f'<{count}I', blob, pos)


def handset(etc):
    xml = ElementTree.parse(etc / 'usecaseKvManager.xml')
    tx, = xml.findall(".//stream[@type='PAL_STREAM_VOICE_CALL']/keys_and_values[@Direction='TX']")
    assert 'VOICEMMODE1' in tx.attrib['VSID'].split(',')
    inputs = xml.findall(".//devicepp[@id='PAL_DEVICE_IN_HANDSET_MIC']/keys_and_values")
    mic, = [e for e in inputs if e.attrib == {'StreamType': 'PAL_STREAM_VOICE_CALL'}]
    keys = {int(k.get('key'), 16): int(k.get('value'), 16)
            for node in (tx, mic) for k in node.findall('graph_kv')}
    assert keys == {0xa3000000: 0xa3000004, 0xad000000: 0xad000008,
                    0xb1000000: 0xb1000007, 0xb3000000: 0xb3000001}
    return keys


def chunks(data):
    assert data[:4] == b'ACDB' and words(data, 8, 1) == (len(data) - 12,)
    result, pos = {}, 12
    while pos < len(data):
        tag, size = unpack_from('<4sI', data, pos)
        pos += 8
        assert tag not in result
        result[tag] = data[pos:pos + size]
        pos += size
    assert pos == len(data)
    return result


def graph_parameters(db, keys):
    tags, lookup, pool = [db[k] for k in (b'GKVT', b'GKVL', b'POOL')]
    hits, pos = [], 4
    for _ in range(words(tags, 0, 1)[0]):
        n, rows = words(tags, pos, 2)
        pos += 8
        for _ in range(rows):
            *ids, at = words(tags, pos, n + 1)
            pos += 4 * (n + 1)
            if len(ids) != len(keys) or set(ids) != keys.keys():
                continue
            count, length = words(lookup, at, 2)
            assert count == n
            at += 8
            for _ in range(length):
                *values, _, props = words(lookup, at, n + 2)
                at += 4 * (n + 2)
                if dict(zip(ids, values)) == keys:
                    hits.append(props)
    if not hits:
        return {}
    start, = hits
    total, count = words(pool, start, 2)
    pos = start + 8
    params = {}
    for _ in range(count):
        sg, size, driver = words(pool, pos, 3)
        assert sg not in params
        params[sg] = {}
        cursor = pos + 12 + driver
        length, = words(pool, cursor, 1)
        cursor += 4
        end = cursor + length
        assert end <= pos + size + 8 <= len(pool)
        while cursor < end:
            iid, pid, length = words(pool, cursor, 3)
            cursor += 12
            assert cursor + length <= end and (iid, pid) not in params[sg]
            params[sg][iid, pid] = pool[cursor:cursor + length]
            cursor += (length + 7) & ~7
        assert cursor == end
        pos += size + 8
    assert pos == start + total + 4
    return params


def subgraphs(db, keys):
    params = graph_parameters(db, keys)
    groups, modules = set(params), {}
    for sg, table in params.items():
        raw = table[1, 0x08001002]  # module lists, one per container
        assert len(raw) % 4 == 0
        config = words(raw, 0, len(raw) // 4)
        j = 1
        for _ in range(config[0]):
            group, _, n = config[j:j + 3]
            assert group == sg
            j += 3
            for _ in range(n):
                mid, instance = config[j:j + 2]
                assert instance not in modules
                modules[instance] = mid
                j += 2
        assert j == len(config)
    assert groups == {0xb0000039, 0xb000003e, 0xb000003f}
    assert (modules[0x43af], modules[0x4199], modules[0x41b0]) == (0x07001024, 0x0700105a, 0x07001056)
    return groups


def control_block(db, groups):
    # SCLU selects a pair of subgraphs. SCDE holds parameter IDs, SCDO their pool offsets.
    lut, params, offsets, pool = [db[k] for k in (b'SCLU', b'SCDE', b'SCDO', b'POOL')]
    assert len(lut) == 4 + 16 * words(lut, 0, 1)[0]
    links, data = [], set()
    for pos in range(4, len(lut), 16):
        src, dst, x, y = words(lut, pos, 4)
        if not {src, dst} <= groups:
            continue
        count, = words(params, x, 1)
        assert count == words(offsets, y, 1)[0]
        for i in range(count):
            iid, pid = words(params, x + 4 + 8*i, 2)
            off, = words(offsets, y + 4 + 4*i, 1)
            size, n = words(pool, off, 2)
            assert iid == 1 and n == 1
            if pid == 0x08001004:
                assert size == 20
                data.add(words(pool, off + 8, 4))
                continue
            assert pid == 0x08001061 and size == 52
            link = list(words(pool, off + 8, 12))
            # The topology uses a local instance number for the same CODEC_DMA_SOURCE.
            for k in (0, 2):
                if link[k] == 0x43af:
                    link[k] = 0x6090
            links.append(link)
    assert data == {(0x4167, 13, 0x4199, 2), (0x41a8, 1, 0x47b8, 2)}
    assert len(links) == 3
    assert [l[8] for l in links] == [0x08001089, 0x080010c2, 0x080010c2]
    return pack('<5I', 1, 0x08001061, 148, 0, 3) + b''.join(pack('<12I', *l) for l in links) + bytes(4)


def linux_graph(topology):
    digest = sha256(topology.read_bytes()).hexdigest()
    base = 'd102f7ab7601559a6a0adaa851481e3d12977d1d55b8f39a1629f070814ffad9'
    test = '53f18ad3ade03b56710bc0fa0e0eb9609b948476e19a587e58da6067b7de54b7'
    assert digest in (base, test)
    with TemporaryDirectory() as temp:
        cfg = Path(temp) / 'decoded.conf'
        subprocess.run(['alsatplg', '-d', topology, '-o', cfg], check=True)
        text = cfg.read_text()
    instances = {}
    for body in re.findall(r"'[^']+:tuple0' \{(.+?)\n\t\}", text, re.S):
        t = {int(k): int(v) for k, v in re.findall(r'token(\d+) (\d+)', body)}
        if 201 in t:
            assert t[201] not in instances
            instances[t[201]] = t
    assert [(instances[i][1], instances[i][200]) for i in (0x6090, 0x4199, 0x41b0)] == [
        (120, 0x07001024), (5, 0x0700105a), (5, 0x07001056)]
    assert (instances[0x41a8][209], instances[0x41a8][207]) == (0x47b8, 2)
    assert (instances[0x4614][212], instances[0x4614][211]) == (0x4199, 4)
    assert instances[0x60a2][200] == 0x0700100a
    assert (0x458e in instances) == (digest == test)
    if digest == test:
        assert (instances[0x4591][1], instances[0x4591][209], instances[0x4591][207]) == (3, 0x458b, 2)
    print('PASS pinned topology source 6090, TX 4199 and 41b0, echo reference and stream input')


def driver(qdsp, expected):
    src = (qdsp / 'audioreach.c').read_text()
    header = (qdsp / 'audioreach.h').read_text()
    includes = re.search(r'^#define APM_MODULE_INSTANCE_ID\s+0x\w+', header, re.M)[0] + '\n'
    for name in ('apm_module_param_data', 'apm_prop_data'):
        includes += re.search(r'^struct ' + name + r'\s*\{.+?^} __packed;', header, re.S | re.M)[0] + '\n'
    includes += '#define APM_MODULE_PARAM_DATA_SIZE sizeof(struct apm_module_param_data)\n'
    includes += src[src.index('#define APM_PARAM_ID_MODULE_CTRL_LINK_CFG'):src.index('struct apm_graph_open_params {')]
    includes += src[src.index('#define AR_CTRL_PORT_TX_ENDPOINT'):src.index('static int audioreach_count_module(')]
    includes += src[src.index('static int salami_ctrl_link_count('):src.index('/*\n * A topology connection is packed')]
    assert 'cl_sz = APM_CTRL_LINK_PSIZE(clp, nctrl);' in src
    assert 'salami_pack_ctrl_links(params.ctrl_link_data, &link, nctrl);' in src
    with TemporaryDirectory() as temp:
        binary = Path(temp) / 'test'
        (Path(temp) / 'drift.h').write_text(includes)
        for cc, runner in [('gcc', []), ('aarch64-linux-gnu-gcc', ['qemu-aarch64-static'])]:
            subprocess.run([cc, '-std=gnu11', '-O2', '-Wall', '-Wextra', '-Werror', '-static', '-I', temp,
                            Path(__file__).with_suffix('.c'), '-o', binary], check=True)
            result = subprocess.check_output([*runner, binary])
            assert result == expected
            print('PASS', cc, '168 bytes match all COS15 TX control records, nonmatching graphs retain one link')


if __name__ == '__main__':
    if not __debug__ or len(sys.argv) != 4:
        sys.exit('Usage: test-phb110-voice-drift.py COS15_VENDOR_ETC PATCHED_QDSP6 TRIAL_TPLG')
    linux_graph(Path(sys.argv[3]))
    etc = Path(sys.argv[1])
    keys = handset(etc)
    files = sorted((etc / 'acdbdata').glob('*/*.acdb'))
    assert len(files) == 7
    outputs = set()
    for path in files:
        blob = path.read_bytes()
        db = chunks(blob)
        out = control_block(db, subgraphs(db, keys))
        outputs.add(out)
        print('PASS', path.name, sha256(blob).hexdigest(), 'handset default TX graph ->', sha256(out).hexdigest())
    one, = outputs
    driver(Path(sys.argv[2]), one)
