#!/usr/bin/env python3
"""Test the one-boot marker and deadline without touching an actual device."""

import hashlib
from pathlib import Path
import runpy
import tempfile
import unittest


trial = runpy.run_path(str(Path(__file__).resolve().parents[1] / "peripherals/run-salami-ssc-once.py"))


class Timing(unittest.TestCase):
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
