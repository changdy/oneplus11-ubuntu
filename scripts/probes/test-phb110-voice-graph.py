#!/usr/bin/env python3
"""Reconstruct the TX open in QEMU. No DSP or access to a live sound card."""
from hashlib import sha256
from pathlib import Path
import re
import runpy
import sys

mode = runpy.run_path(str(Path(__file__).with_name('test-phb110-voice-tx-mode.py')))
words = mode['words']


def emit(name, kind, rows):
    print(f'static struct audioreach_{kind} {name}[] = {{')
    for row in rows:
        print('    { ' + ', '.join(f'.{k} = {v}' for k, v in row.items()) + ' },')
    print('};')


def generate(path):
    builder = mode['builder']
    assert sha256(path.read_bytes()).hexdigest() in (builder['BASE'], builder['TX_MODE'])
    # Recreate DPCM routing as a precondition. Kernel builds cross-open links.
    graphs = {5: dict(id=5, src_mod_inst_id=0x6091, src_mod_op_port_id=1,
                      dst_mod_inst_id=0x60c2, dst_mod_ip_port_id=2),
              18: dict(id=18), 120: dict(id=120)}
    subs, containers, mods = {}, {}, {}

    def parent(table, key, row, name):
        assert table.setdefault(key, row) == row
        return f'&{name}[{list(table).index(key)}]'

    for body in re.findall(r"'[^']+:tuple0' \{(.+?)\n\t\}", mode['decode'](path), re.S):
        t = {int(k): int(v) for k, v in re.findall(r'token(\d+) (\d+)', body)}
        if t.get(1) not in graphs or 201 not in t:
            continue
        g = f'&graphs[{list(graphs).index(t[1])}]'
        s = parent(subs, t[2], dict(info=g, sub_graph_id=t[2], perf_mode=t[3],
                                    direction=t[4], scenario_id=t[5]), 'subgraphs')
        c = parent(containers, t[100], dict(sub_graph=s, container_id=t[100],
                   capability_id=t[101], stack_size=t[102], graph_pos=t[103],
                   proc_domain=t[104]), 'containers')
        iid = t[201]
        assert iid not in mods and t[203] <= 2 and t.get(208, iid) == iid
        m = mods[iid] = dict(container=c, module_id=t[200], instance_id=iid,
                             max_ip_port=t[202], max_op_port=t[203], src_mod_inst_id=t.get(208, 0))
        links = 0
        for keys in ((206, 207, 209), (210, 211, 212))[:t[203]]:
            if all(t.get(k) for k in keys):
                for key, name in zip(keys, ('src_mod_op_port_id', 'dst_mod_ip_port_id', 'dst_mod_inst_id')):
                    m[f'{name}[{links}]'] = t[key]
                links += 1
        m['num_connections'] = links
    assert len(mods) == 45 and set(subs) == {0x400c, 0x400d, 0x4009, 0x400a}
    emit('graphs', 'graph_info', graphs.values())
    emit('subgraphs', 'sub_graph', subs.values())
    emit('containers', 'container', containers.values())
    emit('modules', 'module', mods.values())


def packet(log, perf):
    text = log.read_text()
    length, = re.findall(r'PHB110-TX-GRAPH bytes (\d+)', text)
    data = bytearray()
    for pos, raw in re.findall(r'PHB110-TX-GRAPH (\d{4}) ([0-9a-f]+)', text):
        assert int(pos) == len(data)
        data.extend(bytes.fromhex(raw))
    assert len(data) == int(length) == 2552
    params, at = {}, 0
    while at < len(data):
        iid, pid, size, err = words(data, at, 4)
        assert not err and size % 4 == 0 and (iid, pid) not in params
        at += 16
        end = at + size
        params[iid, pid] = data[at:end]
        at = (end + 7) & ~7
        assert not any(data[end:at])
    assert at == len(data) and len(params) == 7
    sg = params[1, 0x08001001]
    assert sg[-4:] == bytes(4)
    groups = mode['props'](sg[:-4])
    assert list(groups) == [0x400c, 0x400d]
    for props in groups.values():
        assert props == {0x0800100e: (perf,), 0x0800100f: (1,),
                         0x08001010: (3,), 0x080010cc: (0xffffffff,)}
    containers = mode['props'](params[1, 0x08001000])
    assert len(containers) == 3
    for group, position in ((0x400c, 3), (0x400d, 1)):
        assert containers[group][0x08001011] == (1, 0x0b001000)
        assert containers[group][0x08001012] == (position,)
    assert words(params[1, 0x08001002], 0, 1) == (3,)
    assert words(params[1, 0x08001003], 0, 1) == (39,)
    conn = params[1, 0x08001004]
    count, = words(conn, 0, 1)
    links = {words(conn, 4 + i * 16, 4) for i in range(count)}
    assert count == len(links) == 44
    assert {(0x6091, 1, 0x60c2, 2), (0x60c2, 1, 0x4199, 2), (0x4614, 41, 0x4199, 4),
            (0x455e, 1, 0x458c, 2), (0x458b, 1, 0x458c, 4), (0x41ad, 1, 0x41ae, 2),
            (0x41ae, 1, 0x60c1, 2), (0x60c1, 1, 0x41b0, 4)} <= links
    assert words(params[1, 0x08001061], 0, 5) == (1, 0x6090, 0x80000009, 0x41b0, 0x80000005)
    roles = mode['props'](params[4, 0x08001162][:-4])
    assert roles[0x400c][0x080011b2] == (1, 0x080011ad, 0x419a)
    assert roles[0x400d][0x080011b2] == (2, 0x08001177, 0x41ae, 0x08001178, 0x41b0)
    print('PASS TX GRAPH_OPEN', sha256(data).hexdigest(), 'mode', perf,
          '2552 bytes, 2 subgraphs, 3 containers, 39 modules, 44 connections, 3 VCPM tags')
    return data


def compare(control, trial):
    before, after = packet(control, 2), packet(trial, 1)
    diff = [(i, x, y) for i, (x, y) in enumerate(zip(before, after)) if x != y]
    assert diff == [(36, 2, 1), (92, 2, 1)]
    print('PASS only TX performance modes changed at payload offsets 36 and 92')


if __name__ == '__main__':
    if not __debug__:
        sys.exit('Checks require assertions')
    if len(sys.argv) == 3 and sys.argv[1] == 'generate':
        generate(Path(sys.argv[2]))
    elif len(sys.argv) == 4 and sys.argv[1] == 'compare':
        compare(*map(Path, sys.argv[2:]))
    else:
        sys.exit('Usage: test-phb110-voice-graph.py generate TPLG | compare CONTROL_LOG TRIAL_LOG')
