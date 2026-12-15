#!/usr/bin/env python3
"""Test the one-boot marker and deadline without touching an actual device."""

import hashlib
from pathlib import Path
import runpy
import tempfile
import unittest
from unittest.mock import patch


trial = runpy.run_path(str(Path(__file__).resolve().parents[1] / "peripherals/run-salami-ssc-once.py"))


class Timing(unittest.TestCase):
    def test_preflight_then_edges(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            image = root / "fixture"
            data = b"abcdefgh" * 32768
            image.write_bytes(data)
            digest = hashlib.sha256(data).hexdigest()
            (root / "SHA256SUMS").write_text(f"{digest}  fixture\n")
            with self.assertRaises(RuntimeError):
                trial["prepare"](root, image)
            self.assertFalse((root / "boot-a.check").exists())
            with patch.dict(trial["prepare"].__globals__, BOOT=digest):
                trial["prepare"](root, image)
                self.assertFalse((root / "armed").exists())
                trial["checked_boot"](root, image)
                for altered in (b"X" + data[1:], data[:-1] + b"X", data + data, data[:8]):
                    image.write_bytes(altered)
                    with self.assertRaises(RuntimeError):
                        trial["checked_boot"](root, image)

    def bridge(self, *, now=18, live=True, loaded=False, busy=False, rc=0, ready=True):
        # Never inspect the host's modules or execute a loader in this test.
        def exists(path):
            return busy if path.name == "salami-als.lock" else loaded

        fn = trial["ensure_fastrpc"]
        with patch.dict(fn.__globals__, uptime=lambda: now, adsp_running=lambda: live,
                        wait_ready=lambda *unused: ready and now < 26), \
                patch.object(Path, "exists", exists), \
                patch("subprocess.run") as loader:
            loader.return_value.returncode = rc
            try:
                fn()
            finally:
                if loaded or not live or busy or now >= 26:
                    loader.assert_not_called()
                else:
                    loader.assert_called_once_with(["/usr/sbin/insmod", trial["MODULE"]], timeout=4)

    def test_bridge_once_or_already_loaded(self):
        self.bridge()
        self.bridge(loaded=True)

    def test_bridge_fail_closed(self):
        for case in (dict(now=26), dict(live=False), dict(busy=True), dict(rc=1),
                     dict(ready=False), dict(loaded=True, ready=False)):
            with self.subTest(case=case), self.assertRaises(RuntimeError):
                self.bridge(**case)

    def test_direct_hash(self):
        with tempfile.TemporaryDirectory() as directory:
            image = Path(directory) / "fixture"
            image.write_bytes(b"abcdefgh" * (131072 + 512))
            expected = hashlib.sha256(image.read_bytes()).hexdigest()
            self.assertEqual(trial["boot_digest"](image), expected)
            self.assertEqual(hashlib.sha256(image.read_bytes()).hexdigest(), expected)

    def test_single_attempt(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self.assertFalse(trial["claim"](root))
            (root / "armed").mkdir()
            self.assertTrue(trial["claim"](root))
            self.assertFalse(trial["claim"](root))

    def test_reject_nonempty_marker(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "armed").mkdir()
            (root / "armed/keep").touch()
            with self.assertRaises(OSError):
                trial["claim"](root)

    def test_window(self):
        def run(start, ready):
            now = start

            def sleep(seconds):
                nonlocal now
                now += seconds
                self.assertLess(now, 27)

            return trial["wait_ready"](lambda: now >= ready, lambda: now, sleep)

        self.assertTrue(run(9, 14))
        self.assertTrue(run(25.5, 25.5))
        self.assertFalse(run(26, 25))
        self.assertFalse(run(80, 10))
        self.assertFalse(run(9, 40))


if __name__ == "__main__":
    unittest.main()
