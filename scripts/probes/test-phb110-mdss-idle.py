#!/usr/bin/env python3
"""Offline tests only. Optionally replay the captured PHB110 A/B lab directory."""
import importlib.util
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

path = Path(__file__).resolve().parents[1] / "phb110-mdss-idle.py"
spec = importlib.util.spec_from_file_location("f1", path)
f1 = importlib.util.module_from_spec(spec)
spec.loader.exec_module(f1)
REPLAY = None

START = """\
60000000000 10 mdss vote 0x50030 0x624a83be 0x624a83be 0 0
61000000000 10 other dsi-frame 0x50030 0x0 0x0 0 0
121000000000 3 other release 0x0 0x2 0x1 0 0
121000000001 3 other runtime-ready 0x50030 0x1 0x1 0 0
128000000001 20 mdss vote 0x50030 0x600001df 0x600001df 0 0
128000000004 0 other irq-rr 0x50030 0x600001df 0x10101 0 128000000003
128000000005 20 mdss result 0x0 0x1 0x0 0 0
"""
LOW = """\
180000000001 9 mdss vote 0x50030 0x40000000 0x60004001 0 0
180000000004 0 other irq-rr 0x50030 0x60004001 0x10101 0 180000000003
180000000005 9 mdss result 0x0 0x1 0x1 0 0
"""
HIGH = """\
182100000001 20 mdss vote 0x50030 0x600001df 0x600001df 0 0
182100000004 0 other irq-rr 0x50030 0x600001df 0x10101 0 182100000003
182100000005 20 mdss result 0x0 0x1 0x0 0 0
"""


def trace(body):
    return (f"frozen=0 count={len(body.splitlines())}\n"
            "ns pid origin event addr a b ret published_ns\n" + body)


class Policy(unittest.TestCase):
    def test_gate(self):
        self.assertEqual(f1.ready(f1.history(trace(START))), 128000000005)
        for old, new in [("runtime-ready", "other"), ("dsi-frame", "other"),
                         ("0x2 0x1", "0x3 0x1"), ("1210", "1190"),
                         ("0x624a83be", "0x40000000"), ("0x10101", "0x101"),
                         ("frozen=0", "frozen=1"), ("count=7", "count=6")]:
            with self.subTest(old=old), self.assertRaises(RuntimeError):
                f1.ready(f1.history(trace(START).replace(old, new)))
        with self.assertRaises(RuntimeError):
            f1.ready(f1.history(trace(START + LOW + HIGH)))

    def test_matching(self):
        since = f1.ready(f1.history(trace(START)))
        low = f1.transition(f1.history(trace(START + LOW)), since, True)
        rows = f1.history(trace(START + LOW + HIGH))
        self.assertEqual(f1.transition(rows, low, False), 182100000001)
        with self.assertRaises(RuntimeError):
            f1.transition(rows, rows[-1].ns, False)
        for old, new in [("irq-rr", "irq-async"), ("0x10101", "0x101"),
                         ("0x60004001", "0x40000000"), ("9 mdss result", "5 mdss result"),
                         ("180000000003", "128000000003"), ("0x1 0x1 0", "0x1 0x1 -110"),
                         ("0x1 0x1 0", "0x1 0x0 0")]:
            with self.subTest(old=old), self.assertRaises(RuntimeError):
                f1.transition(f1.history(trace(START + LOW.replace(old, new))), since, True)

    def test_cleanup(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            (tmp / "control").write_text("on")
            (tmp / "runtime_status").write_text("active")
            (tmp / "runtime_suspended_time").write_text("50")
            (tmp / "boot").write_text("test")
            (tmp / "trace").write_text(trace(START))
            (tmp / "dpms").write_text("Off")
            (tmp / "enabled").write_text("disabled")
            (tmp / "state").write_text("active=0")
            (tmp / "card1-DSI-1").mkdir()

            def values(name):
                p = Path(name)
                return (tmp / p.name).read_text().strip()

            def interrupt(*_):
                self.assertEqual(values("control"), "auto")
                raise InterruptedError

            with (patch.multiple(f1, PM=tmp, BOOT=tmp/"boot", TRACE=tmp/"trace",
                                 identify=lambda _: None, interrupts=lambda: [0, 0],
                                 read=values, wait_for=interrupt),
                  patch.object(Path, "glob", return_value=[tmp / "card1-DSI-1"]),
                  patch.object(f1, "Greeter") as greeter):
                greeter.return_value.power.return_value = "i 3"
                with self.assertRaises(InterruptedError):
                    f1.window("test", True)
                self.assertEqual(values("control"), "on")
                greeter.return_value.power.assert_called_once_with()

    def test_captures(self):
        if not REPLAY:
            self.skipTest("optional lab captures absent")
        for variant in ("D", "E", "F", "G"):
            with self.subTest(lab=variant), self.assertRaises(RuntimeError):
                # F here still had the panel enabled.
                f1.ready(f1.history((REPLAY / f"attended-{variant}/history.log").read_text()))
        f1.ready(f1.history((REPLAY / "attended-F2/history.log").read_text()))
        for seconds in (2, 15, 300):
            rows = f1.history((REPLAY / f"attended-F/after-{seconds}.log").read_text())
            vote = [r for r in rows if r.event == "vote" and r.addr == f1.MM0
                    and r.a == f1.ZERO][-1]
            before = [r for r in rows if r.ns < vote.ns]
            if seconds == 2:
                f1.ready(before)
            end = next(i for i, r in enumerate(rows) if r.event == "result"
                       and r.pid == vote.pid and r.ns > vote.ns)
            low = f1.transition(rows[:end+1], max(r.ns for r in before), True)
            f1.transition(rows, low, False)


if __name__ == "__main__":
    if len(sys.argv) >= 3 and sys.argv[1] == "--replay":
        REPLAY = Path(sys.argv[2])
        del sys.argv[1:3]
    unittest.main()
