#!/usr/bin/env python3
"""Synthetic regression checks for the lab J through P history parser. No device access."""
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

    def test_deferred_mm1(self):
        earlier = """\
350 7 sync vote 0x50034 0x40000000 0x60000001 0 0
380 0 other irq-rr 0x50034 0x60000001 0x10101 0 370
390 7 sync result 0 2 2 0 0
"""
        handoff = """\
120000000050 3 other release 0 0 1 0 0
120000000055 3 other mm1-defer 0x50034 2 600 0 0
120000000060 3 other split-ready 0x50030 1 1 0 0
"""
        base = BASE.split("120000000040")[0] + earlier + handoff
        before = V["history"](capture(base))
        resume = START[len(BASE):].split("183000000030")[0] + SECOND.splitlines()[-1] + "\n"
        good = base + resume + OK[len(SECOND):]
        V["verify"](before, V["history"](capture(good)), split=True, defer=True)
        registers = ("MM boot registers cmd=0 addr=0x50030 data=0x600001df msgid=0x10108 status=0x101\n"
                     "MM boot prior-ack addr=0x50030 publish_ns=180000000030 irq_ns=0\n"
                     "MM boot prior-ack addr=0x50034 publish_ns=370 irq_ns=380\n")
        expiry = """\
720000100000 0 other irq-rr 0x50034 0x40000000 0x10101 0 720000090000
720000200000 8 other mm1-expire 0x50034 2 0 0 0
"""
        expired = V["history"](capture(base + expiry))
        def shift(events):
            return events.replace("180000000", "780000000").replace(
                "183000000", "783000000").replace("193000000", "793000000")
        late = V["history"](capture(base + expiry + shift(good[len(base):])))
        V["verify"](expired, late, split=True, defer=True, expired=True)
        frozen = capture(base + expiry + shift(resume + ERROR), 1)
        after_drop = shift(registers).replace("370", "720000090000")
        V["verify_timeout"](expired, frozen, after_drop, split=True, defer=True, expired=True)
        with self.assertRaises(RuntimeError):
            V["verify_timeout"](expired, frozen, shift(registers), split=True, defer=True, expired=True)
        with self.assertRaises(RuntimeError):
            V["verify"](expired, late, split=True, defer=True)
        with self.assertRaises(RuntimeError):
            V["verify"](before, V["history"](capture(good)), split=True, defer=True, expired=True)
        for old, new in (("720000090000", "710000090000"), ("mm1-expire", "missing"),
                         ("0x10101", "0x101"), ("0x40000000", "0x60000001")):
            with self.subTest(old=old), self.assertRaises(RuntimeError):
                V["baseline"](V["history"](capture(base + expiry.replace(old, new))), True, True, True)
        snapshot = capture(base + resume + ERROR, 1)
        V["verify_timeout"](before, snapshot, registers, split=True, defer=True)
        with self.assertRaises(RuntimeError):
            V["verify_timeout"](before, snapshot, registers.replace("370", "366"), split=True, defer=True)
        with self.assertRaises(RuntimeError):
            V["baseline"](before, True)
        for old, new in (("mm1-defer", "missing"), ("2 600", "2 60"), ("2 2 0", "2 0 0"),
                         ("0x60000001", "0x40000000"), ("370", "330"), ("release 0 0", "release 0 2")):
            with self.subTest(old=old), self.assertRaises(RuntimeError):
                V["baseline"](V["history"](capture(base.replace(old, new))), True, True)
        for extra in ("184000000000 5 sync vote 0x50034 0x40000000 0x40000000 0 0\n",
                      "721000000000 5 mdss request 0 0 0 0 0\n"):
            with self.assertRaises(RuntimeError):
                V["verify"](before, V["history"](capture(good + extra)), split=True, defer=True)

    def test_mm1_pulse(self):
        prefix = START.split("183000000030")[0]
        pulse = """\
183000000030 5 mdss mm1-start 0x50034 0x60000001 1 0 0
183000000050 0 other irq-rr 0x50034 0x60000001 0x10101 0 183000000040
183000000060 5 mdss mm0-only 0x50030 0x600001df 1 0 0
183000000080 0 other irq-rr 0x50030 0x600001df 0x10101 0 183000000070
183000000081 5 mdss mm1-stop 0x50034 0x40000000 1 0 0
183000000088 0 other irq-rr 0x50034 0x40000000 0x10101 0 183000000085
"""
        good = prefix + pulse + "183000000090" + OK.split("183000000090")[1]
        def verify(text):
            V["verify"](self.before, V["history"](capture(text)), split=True, pulse=True)
        verify(good)
        for old, new in (("mm1-start", "missing"), ("mm1-stop", "missing"),
                         ("183000000085", "183000000079"), ("183000000040", "183000000010"),
                         ("0x60000001", "0x60004001"), ("0x40000000 0x10101 0 183", "0x40000000 0x101 0 183")):
            with self.subTest(old=old), self.assertRaises(RuntimeError):
                verify(good.replace(old, new))
        with self.assertRaises(RuntimeError):
            self.success(good)
        for i, (addr, word, last0, last1) in enumerate((
                ("0x50034", "0x60000001", 180000000030, 120000000010),
                ("0x50030", "0x600001df", 180000000030, 183000000040),
                ("0x50034", "0x40000000", 183000000070, 183000000040))):
            partial = prefix + "".join(pulse.splitlines(keepends=True)[:2*i+1])
            frozen = capture(partial + ERROR, 1)
            regs = (f"MM boot registers cmd=0 addr={addr} data={word} msgid=0x10108 status=0x101\n"
                    f"MM boot prior-ack addr=0x50030 publish_ns={last0} irq_ns=0\n"
                    f"MM boot prior-ack addr=0x50034 publish_ns={last1} irq_ns=0\n")
            V["verify_timeout"](self.before, frozen, regs, split=True, pulse=True)
            for bad in (regs.replace(word, "0x00000000"), regs.replace(str(last1), "999")):
                with self.assertRaises(RuntimeError):
                    V["verify_timeout"](self.before, frozen, bad, split=True, pulse=True)

        # O stages MM0 before the MM1 tail. The non-tail record alone
        # cannot replace the separately acknowledged MM0 transaction.
        stage = "183000000025 5 mdss mm0-stage 0x50030 0x200001df 0 0 0\n"
        issued = "183000000045 0 other irq-async 0x50030 0x200001df 0x101 0 183000000040\n"
        pair = good.replace("183000000030 5", stage + "183000000030 5").replace(
            "183000000050 0", issued + "183000000050 0")
        def check_pair(text):
            V["verify"](self.before, V["history"](capture(text)), split=True, pulse=True, pair=True)
        check_pair(pair)
        for bad in (good, pair.replace(issued, ""), pair.replace(stage, ""),
                    pair.replace("0x200001df", "0x600001df"), pair.replace("irq-async", "irq-rr"),
                    pair.replace("183000000080 0 other irq-rr", "183000000080 0 other missing")):
            with self.assertRaises(RuntimeError):
                check_pair(bad)
        regs = ("MM boot slot control=0x1010000 status=0x0 cmd-enable=0x3/0x3\n"
                "MM boot requested cmd=0 addr=0x50030 data=0x200001df rr=0\n"
                "MM boot requested cmd=1 addr=0x50034 data=0x60000001 rr=1\n"
                "MM boot registers cmd=0 addr=0x50030 data=0x200001df msgid=0x10008 status=0x101\n"
                "MM boot registers cmd=1 addr=0x50034 data=0x60000001 msgid=0x10108 status=0x101\n"
                "MM boot prior-ack addr=0x50030 publish_ns=180000000030 irq_ns=0\n"
                "MM boot prior-ack addr=0x50034 publish_ns=120000000010 irq_ns=0\n")
        saved = capture(pair.split(issued)[0] + ERROR, 1)
        V["verify_timeout"](self.before, saved, regs, split=True, pulse=True, pair=True)
        for bad in (regs.replace("0x3/0x3", "0x1/0x3"), regs.replace("rr=0", "rr=1"),
                    regs.replace("0x10008", "0x10108"), regs.replace("cmd=1", "cmd=0"),
                    regs.replace("0x200001df", "0x600001df"), regs.replace("status=0x101", "status=0x10101")):
            with self.assertRaises(RuntimeError):
                V["verify_timeout"](self.before, saved, bad, split=True, pulse=True, pair=True)

    def test_before_gdsc(self):
        pre = "183000000001 5 other pre-gdsc 0 0 400000 0 0\n"
        begin = START.split("183000000030")[0].replace("183000000010 5", pre + "183000000010 5")
        begin += "183000000030 5 mdss mm0-only 0x50030 0x600001df 1 0 0\n"
        post = "183000000100 5 other gdsc-on 0 1 1 0 0\n"
        success = begin + OK[OK.index("183000000080"):OK.index("183000000100")] + post + """\
183000000110 5 mdss vote 0x50030 0x600001df 0x600001df 0 0
183000000140 0 other irq-rr 0x50030 0x600001df 0x10101 0 183000000120
183000000150 5 mdss result 0 1 0 0 0
183000000170 5 mdss cn1-result 0x50020 0x6000006b 1 0 0
183000000180 5 other gdsc-resume 0 0 0 0 0
"""
        def check(text):
            V["verify"](self.before, V["history"](capture(text)), split=True, early=True)
        check(success)
        for bad in (success.replace(pre, ""), success.replace(post, ""), success.replace("gdsc-resume", "lost"),
                    success.replace("gdsc-on 0 1", "gdsc-on 0 0"), success.replace("183000000100", "183000000075"),
                    success.replace("183000000140 0 other irq-rr", "183000000140 0 other lost"),
                    success.replace("183000000110 5", "183000000110 6"),
                    success.replace(post, post+"183000000101 0 other irq-rr 0x50034 0x60000001 0x10101 0 0\n")):
            with self.assertRaises(RuntimeError):
                check(bad)
        regs = ("MM boot registers cmd=0 addr=0x50030 data=0x600001df msgid=0x10108 status=0x101\n"
                "MM boot prior-ack addr=0x50030 publish_ns=180000000030 irq_ns=0\n"
                "MM boot prior-ack addr=0x50034 publish_ns=120000000010 irq_ns=0\n")
        V["verify_timeout"](self.before, capture(begin + ERROR, 1), regs, split=True, early=True)
        for bad in (begin + post, begin.replace(pre, "")):
            with self.assertRaises(RuntimeError):
                V["verify_timeout"](self.before, capture(bad + ERROR, 1), regs, split=True, early=True)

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
