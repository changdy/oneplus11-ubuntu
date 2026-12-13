#!/usr/bin/env python3
"""Offline tests only. Optionally replay the captured PHB110 A/B lab directory."""
import argparse
from collections import Counter
import importlib.util
from pathlib import Path
import re
import sys
import tempfile
import unittest
from unittest.mock import patch
from uuid import UUID

path = Path(__file__).resolve().parents[1] / "phb110-mdss-idle.py"
spec = importlib.util.spec_from_file_location("f1", path)
f1 = importlib.util.module_from_spec(spec)
spec.loader.exec_module(f1)
REPLAY = None
SERIES = None

START = """\
60000000000 10 mdss vote 0x50030 0x624a83be 0x624a83be 0 0
61000000000 10 other dsi-frame 0x50030 0x0 0x0 0 0
120999999999 0 other irq-rr 0x50034 0x40000000 0x10101 0 120999999900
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
                         ("frozen=0", "frozen=1"), ("count=8", "count=7")]:
            with self.subTest(old=old), self.assertRaises(RuntimeError):
                f1.ready(f1.history(trace(START).replace(old, new)))
        with self.assertRaises(RuntimeError):
            f1.ready(f1.history(trace(START + LOW + HIGH)))

    def test_early_blank(self):
        lines = START.splitlines(keepends=True)
        blank = "".join(lines[-3:]).replace("128000", "120535")
        handoff = "".join(lines[2:-3])
        early = "".join(lines[:2]) + blank + handoff
        self.assertEqual(f1.ready(f1.history(trace(early))), 121000000001)
        for old, new in [("0x50034", "0x50030"), ("0x40000000", "0x60004001"),
                         ("120999999900", "120535000004"), ("120535", "60535"),
                         ("20 mdss result", "21 mdss result"),
                         ("0x10101 0 120999", "0x101 0 120999")]:
            with self.subTest(old=old), self.assertRaises(RuntimeError):
                f1.ready(f1.history(trace(early.replace(old, new))))
        with self.assertRaises(RuntimeError):
            f1.ready(f1.history(trace(early + handoff.splitlines(keepends=True)[0])))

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
        for capture in sorted((REPLAY / "night-f1").glob("r[123]/before.log")):
            f1.ready(f1.history(capture.read_text()))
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

    def test_series(self):
        """Replay F1.1 startup, four restarts and the return to the installed system."""
        if not SERIES:
            self.skipTest("optional F1.1 series absent")
        seen = set()
        previous = None
        baseline = Counter(line.strip() for line in
                           (SERIES / "baseline-errors.log").read_text().splitlines())
        checks = (SERIES / "v1/pre-readback.log").read_text().splitlines()
        self.assertEqual(len(set(checks)), 16)
        self.assertTrue(set(checks) <= set((SERIES / "installed.log").read_text().splitlines()))
        for name in ("v1", "v2", "v3", "v4", "v5"):
            directory = SERIES / name

            def read(file):
                return (directory / file).read_text().strip()

            boot = str(UUID(read("boot-id")))
            self.assertNotIn(boot, seen)
            self.assertNotEqual(boot, read("original-id"))
            if previous:
                self.assertEqual(read("original-id"), previous)
            seen.add(boot)
            previous = boot
            self.assertEqual(read("boot-attempt"),
                             "395c5158a074ff128c019528861f774d0505a6ba69379d807fcfbb4e62e2ab45")
            self.assertEqual(read("fastboot.log").count("OKAY"), 2)
            for flag in ("current-slot: a", "slot-unbootable:a: no", "slot-successful:a: yes"):
                self.assertIn(flag, read("fastboot.log").splitlines())
            self.assertIn(f"boot={boot} kernel=phb110-lab-f notes_sha256={f1.NOTES}",
                          read("postcheck.log"))
            self.assertIn("loaded msm " + f1.MSM, read("postcheck.log"))
            self.assertEqual(read("readback.log").splitlines(), checks)
            self.assertRegex(read("display.log"), boot[:8] + r" up=\S+ dpms=On enabled=enabled "
                             r"light=[1-9]\d* control=on pm=active class=greeter")
            self.assertIn("dpms=Off enabled=disabled", read("display.log").splitlines()[-1])
            before = f1.history(read("before.log"))
            after = f1.history(read("after.log"))
            self.assertEqual(before, after[:len(before)])
            start = f1.ready(before)
            votes = [r for r in after if r.ns > start and r.addr == f1.MM0 and r.event == "vote"]
            self.assertGreaterEqual(len(votes), 2)
            low = f1.transition(after[:after.index(votes[1])], start, True)
            wake = f1.transition(after, low, False)
            self.assertGreaterEqual(wake - low, 2_000_000_000)
            unit = read("unit.log")
            self.assertIn(f"salami-f1-1-{boot[:8]}.service: Deactivated successfully.", unit)
            for vote, floor in zip(votes[:2], (1, 0)):
                delay, _ = f1.receipt(after, vote, floor)
                self.assertIn(f"MM0 t={vote.ns} {vote.a:#x}->{vote.b:#x} ack_ns={delay}", unit)
            result = re.search(r"PASS F1\.1 suspended_ms=(\d+) kms=(\d+) dsi=(\d+) "
                               r"brightness=(\d+) control=on", unit)
            self.assertIsNotNone(result)
            ms, kms, dsi, light = map(int, result.groups())
            self.assertGreaterEqual(ms, 2000)
            self.assertGreater(min(kms, dsi, light), 0)
            self.assertIn("readonly_ufs_probe=65536 bytes", read("health.log"))
            for stage in ("boot", "before", "after"):
                self.assertEqual(read(stage + "-alerts.log"), "clear")
                self.assertEqual(read(stage + "-errors.log"), read("boot-errors.log"))
            # Startup deltas still need review against earlier kernels.
            actual = Counter(line.strip() for line in read("boot-errors.log").splitlines())
            for line, count in (actual - baseline).items():
                print(name, "startup delta", count, line)
        restored = SERIES / "return"
        self.assertEqual((restored / "original-id").read_text().strip(), previous)
        boot = str(UUID((restored / "boot-id").read_text().strip()))
        self.assertNotIn(boot, seen)
        report = (restored / "installed.log").read_text()
        self.assertIn(boot, report)
        self.assertIn("readonly_ufs_probe=65536 bytes", report)
        self.assertTrue(set(checks) <= set(report.splitlines()))
        self.assertIn("control=on pm=active class=greeter", (restored / "display.log").read_text())


if __name__ == "__main__":
    parser = argparse.ArgumentParser(add_help=False, allow_abbrev=False)
    parser.add_argument("--replay", type=Path)
    parser.add_argument("--series", type=Path)
    args, rest = parser.parse_known_args()
    REPLAY, SERIES = args.replay, args.series
    unittest.main(argv=[sys.argv[0], *rest])
