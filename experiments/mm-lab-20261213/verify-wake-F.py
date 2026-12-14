"""Read-only audit of paired PHB110 lab F logs. No device access."""
import re
import sys
from pathlib import Path

if not __debug__:
    raise RuntimeError("enable assertions")
d = Path(__file__).resolve().parent / 'attended-F'


def load(file):
    return (d / file).read_text().strip()


def hist(name):
    head, cols, *lines = load(name).splitlines()
    assert head == 'frozen=0 count=' + str(len(lines))
    assert cols == 'ns pid origin event addr a b ret published_ns'
    rows = []
    for line in lines:
        ns, pid, source, op, addr, a, b, rc, stamp = line.split()
        rows.append((int(ns), source, op, int(addr, 0), int(a, 0), int(b, 0), int(rc), int(stamp)))
    return rows


def check(sec):
    old = hist(f'before-{sec}.log')
    now = hist(f'after-{sec}.log')
    assert old[-1] in now, "cannot establish continuity across trace samples"
    new = now[now.index(old[-1]) + 1:]
    assert new and all(x[6] == 0 for x in new)
    assert not any(x[2] in ('idle-begin', 'idle-end') for x in new)
    votes = [x for x in new if x[2] == 'vote']
    zero, = [x for x in votes if x[4] != x[5]]
    assert zero[1:6] == ('mdss', 'vote', 0x50030, 0x40000000, 0x60004001)
    resume = next(x for x in votes if x[0] > zero[0] and x[3] == 0x50030)
    assert resume[1:6] == ('mdss', 'vote', 0x50030, 0x600001df, 0x600001df)

    def response(req, floor):
        ret = next(x for x in new if x[0] > req[0] and x[2] == 'result' and x[4] & 1)
        assert ret[4:7] == (1, floor, 0)
        ack, = [x for x in new if req[0] < x[0] < ret[0] and
                x[2:6] == ('irq-rr', 0x50030, req[5], 0x10101)]
        assert req[0] <= ack[7] <= ack[0]
        return ack, ret

    idle_ack, _ = response(zero, 1)
    wake_ack, done = response(resume, 0)
    gap = (resume[0] - idle_ack[0]) / 1e9
    assert gap >= sec
    log = load(f'idle-{sec}.log')
    assert 'PASS once:' in log

    def ms(label, expected):
        row, = [s for s in log.splitlines() if s.startswith(label + ' t=')]
        assert expected in row, row
        return int(row.split('suspended_ms=')[-1])

    start = ms('initial', 'control=on status=active')
    idle = ms('idle', 'panel=Off link=disabled control=auto status=suspended')
    end = ms('awake', 'panel=On link=enabled control=on status=active')
    assert end == ms('restored', 'panel=On link=enabled control=on status=active')
    assert end >= idle >= start + sec * 1000
    high, = [x for x in new if x[0] > resume[0] and x[2:5] == ('irq-rr', 0x30080, 4)]
    assert high[7] > done[0]
    info = (f'PASS {sec}s MDSS suspended={end - start}ms gap={gap:.6f}s '
            f'idle_irq={(idle_ack[0] - idle_ack[7])/1000:.3f}us '
            f'wake_irq={(wake_ack[0] - wake_ack[7])/1000:.3f}us '
            f'vote_to_result={(done[0]-resume[0])/1000:.3f}us '
            f'MM1_votes={sum(x[3] == 0x50034 for x in votes)} '
            f'MMCX4_after_result={(high[7] - done[0])/1e6:.6f}ms')
    print(info)
    return info


base = hist('history.log')
release, = [x for x in base if x[2] == 'release']
ready, = [x for x in base if x[2] == 'runtime-ready']
assert any(x[2] == 'dsi-frame' and x[0] < release[0] for x in base)
assert 120_000_000_000 <= release[0] < ready[0]
assert release[4:7] == (2, 1, 0) and ready[3:7] == (0x50030, 1, 1, 0)
assert sys.argv[1:] in ([], ['2'], ['15'], ['300'])
for sec in (2, 15, 300):
    if len(sys.argv) == 1 or sec == int(sys.argv[1]):
        check(sec)
