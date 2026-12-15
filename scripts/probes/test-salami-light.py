#!/usr/bin/env python3
"""Offline evidence checks. These samples do not come from a sensor."""

import runpy
import unittest
from pathlib import Path


collect = runpy.run_path(str(Path(__file__).with_name("check-salami-light.py")))["collect"]


class LightTest(unittest.TestCase):
    def check(self, events, expected):
        times = iter(t for t, _ in events)
        lines = [f"Light sensor measurement: {lux} Lux\n".encode() for _, lux in events]
        output = []
        result = collect(lines, lambda line, **kwargs: output.append(line), lambda: next(times))
        self.assertEqual(result, expected)
        self.assertEqual(output[-1].startswith("PASS"), expected == 0)

    def test_sub_lux_change(self):
        self.check([(0, "8.125"), (1_000_000_000, "8.126")], 0)

    def test_zero_is_valid(self):
        self.check([(0, "3.0"), (2_000_000_000, "0")], 0)

    def test_single(self):
        self.check([(0, "9.0")], 1)

    def test_unchanged(self):
        self.check([(0, "08.1000"), (4_000_000_000, "8.1")], 1)

    def test_queued(self):
        self.check([(0, "12"), (999_999_999, "24")], 1)

    def test_return_to_initial_light(self):
        self.check([(0, "12"), (500_000_000, "24"), (1_499_999_999, "12")], 1)
        self.check([(0, "12"), (500_000_000, "24"), (1_500_000_000, "12")], 0)

    def test_direct_event_time(self):
        output = []
        lines = [b"SSC light event 3000000000 ns 8 Lux\n",
                 b"SSC light event 3000000000 ns 12 Lux\n",
                 b"SSC light event 2000000000 ns 9 Lux\n",
                 b"SSC light event 18446744073709551616 ns 19 Lux\n",
                 b"Light sensor measurement: 32 Lux\n",
                 b"SSC light event 3999999999 ns 13 Lux\n"]
        emit = lambda line, **kwargs: output.append(line)
        self.assertEqual(collect(lines, emit, direct=True), 1)
        self.assertEqual(len(output), 3)
        self.assertIn("event_ns=3000000000", output[0])
        lines.append(b"SSC light event 4000000000 ns 9 Lux\n")
        self.assertEqual(collect(lines, emit, direct=True), 0)
        self.assertEqual(output[-1], "PASS 8 -> 9 lux (3 samples)")

    def test_no_sample(self):
        self.check([], 2)

    def test_missing_service(self):
        output = []
        lines = [b"Unable to initialize light sensor: SSC QMI Service not found\n"]
        self.assertEqual(collect(lines, lambda line, **kwargs: output.append(line)), 2)
        self.assertIn("service 400", output[0])

    def test_bad_or_unrelated(self):
        output = []
        lines = [b"Light sensor measurement: -1.0 Lux\n", b"Light sensor measurement: nan Lux\n",
                 b"Light sensor measurement: 2.0 Lux", b"actual_brightness=123\n",
                 b"DEBUG Light sensor measurement: 8.0 Lux\n"]
        self.assertEqual(collect(lines, lambda line, **kwargs: output.append(line)), 2)
        self.assertEqual(len(output), 1)


if __name__ == "__main__":
    unittest.main()
