#!/usr/bin/env python3
"""Synthetic regression checks for the lab J, K and L history parser. No device access."""
import contextlib
import io
from pathlib import Path
import runpy
import unittest

V = runpy.run_path(str(Path(__file__).with_name("check-phb110-mm0-cycle.py")))
BASE = """\
100 1 mdss cn1-result 0x50020 0x6000006b 1 0 0
200 1 other dsi-frame 0x50030 0 0 0 0
300 2 mdss vote 0x50030 0x600001df 0x600001df 0 0
330 0 other irq-rr 0x50030 0x600001df 0x10101 0 310
340 2 mdss result 0 1 0 0 0
120000000040 0 other irq-rr 0x50034 0x40000000 0x10101 0 120000000010
120000000050 3 other release 0 2 1 0 0
120000000060 3 other split-ready 0x50030 1 1 0 0
"""
START = BASE + """\
180000000010 4 mdss cn1-result 0x50020 0x40000000 1 0 0
180000000020 4 mdss vote 0x50030 0x40000000 0x40000000 0 0
180000000040 0 other irq-rr 0x50030 0x40000000 0x10101 0 180000000030
180000000050 4 mdss result 0 1 0 0 0
180000000060 4 mdss mm0-off 0x50030 0x40000000 1 0 0
183000000010 5 mdss vote 0x50030 0x600001df 0x600001df 0 0
183000000020 5 mdss mem-result 0x50000 0x600e5a73 0x60000008 0 0
183000000030 5 mdss mm0-peak 0x50030 0x60000bb2 1 0 0
"""
SECOND = START + """\
183000000050 0 other irq-rr 0x50030 0x60000bb2 0x10101 0 183000000040
183000000060 5 mdss mm0-only 0x50030 0x600001df 1 0 0
"""
OK = SECOND + """\
183000000080 0 other irq-rr 0x50030 0x600001df 0x10101 0 183000000070
183000000090 5 mdss result 0 1 0 0 0
183000000100 5 mdss cn1-result 0x50020 0x6000006b 1 0 0
"""
ERROR = "193000000000 5 mdss result 0x0 0x1 0x0 -110 0\n"


def capture(lines, frozen=0):
    return (f"frozen={frozen} count={len(lines.splitlines())}\n"
            "ns pid origin event addr a b ret published_ns\n" + lines)


class Peak(unittest.TestCase):
    def setUp(self):
        self.before = V["history"](capture(BASE))

    def success(self, events, word=V["PEAK"]):
        V["verify"](self.before, V["history"](capture(events)), split=True, peak=True, word=word)

    def failure(self, events, data, prior, word=V["PEAK"]):
        registers = (f"MM boot registers cmd=0 addr=0x50030 data={data} msgid=0x10108 status=0x101\n"
                     f"MM boot prior-ack addr=0x50030 publish_ns={prior} irq_ns=0\n")
        V["verify_timeout"](self.before, capture(events + ERROR, 1), registers, split=True, peak=True, word=word)

    def test_transient_average(self):
        def average(events):
            return events.replace("0x60000bb2", "0x60004bb2")
        word = V["AVG_PEAK"]
        self.success(average(OK), word)
        self.failure(average(START), "0x60004bb2", 180000000030, word)
        self.failure(average(SECOND), "0x600001df", 183000000040, word)
        with self.assertRaises(RuntimeError):
            self.success(OK, word)
        with self.assertRaises(RuntimeError):
            self.success(average(OK))
        with self.assertRaises(RuntimeError):
            self.failure(average(START), "0x60000bb2", 180000000030, word)

    def test_order(self):
        self.success(OK)
        for old, new in (("mm0-peak", "missing"), ("mm0-only", "missing"),
                         ("0x60000bb2 0x10101", "0x60000bb2 0x101"),
                         ("183000000070", "183000000055"), ("183000000040", "183000000025"),
                         ("5 mdss mm0-peak", "9 mdss mm0-peak"), ("mem-result", "unrelated")):
            with self.subTest(old=old), self.assertRaises(RuntimeError):
                self.success(OK.replace(old, new))

    def test_timeout(self):
        self.failure(START, "0x60000bb2", 180000000030)
        self.failure(SECOND, "0x600001df", 183000000040)
        for args in ((START, "0x600001df", 180000000030),
                     (SECOND, "0x60000bb2", 183000000040),
                     (SECOND, "0x600001df", 180000000030)):
            with self.assertRaises(RuntimeError):
                self.failure(*args)
        with self.assertRaises(RuntimeError):
            self.success(SECOND)

    def test_second_wake_across_history_wrap(self):
        rows = V["history"](capture(OK))
        self.success(OK)
        def later(r, ns):
            return r._replace(ns=r.ns+ns, published=r.published+ns if r.published else 0)
        idle = rows + [later(self.before[0], 185000000000+i) for i in range(235)]
        idle.extend(later(r, 186000000000) for r in self.before[2:5])
        tail = [later(r, 10000000000) for r in rows[len(self.before):]]
        start = idle[-256:]
        end = (idle + tail)[-256:]
        full = V["verify_repeat"](rows, start, end)
        self.assertEqual(full, idle + tail)
        with self.assertRaises(RuntimeError):
            V["verify_repeat"](rows, start, tail)
        with self.assertRaises(RuntimeError):
            V["verify_repeat"](rows, start, end[1:])

    def test_combined_require_both_receipts_and_release(self):
        up = ("182999999980 0 other irq-rr 0x30080 4 0x10101 0 182999999970\n"
              "182999999990 5 other domain-up 0 256 0 0 0\n")
        drop = "183000000110 5 other domain-drop 0 0 0 0 0\n"
        def combined(events):
            return events.replace("183000000010 5 mdss", up + "183000000010 5 mdss")
        def check(events):
            V["verify"](self.before, V["history"](capture(events)),
                        split=True, domain=True, peak=True)
        successful = combined(OK) + drop
        check(successful)
        for events in (OK, combined(OK), successful.replace("0x30080 4", "0x30080 1"),
                       successful.replace("mm0-peak", "missing")):
            with self.assertRaises(RuntimeError):
                check(events)
        with self.assertRaises(RuntimeError):
            self.success(successful)
        frozen = capture(combined(START) + ERROR, 1)
        registers = ("MM boot registers cmd=0 addr=0x50030 data=0x60000bb2 msgid=0x10108 status=0x101\n"
                     "MM boot prior-ack addr=0x50030 publish_ns=180000000030 irq_ns=0\n"
                     "MM boot prior-ack addr=0x30080 publish_ns=182999999970 irq_ns=0\n"
                     "Salami MM0 domain NOM resume=-110 release=0\n")
        V["verify_timeout"](self.before, frozen, registers, True, True, True)
        with self.assertRaises(RuntimeError):
            V["verify_timeout"](self.before, frozen, registers.replace("release=0", "release=-5"),
                                True, True, True)


if __name__ == "__main__":
    with contextlib.redirect_stdout(io.StringIO()):
        unittest.main()
