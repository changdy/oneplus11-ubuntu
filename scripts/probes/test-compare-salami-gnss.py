#!/usr/bin/env python3
"""Synthetic checks for the read-only and limited-session Salami GNSS probe."""
from pathlib import Path
import runpy
import struct
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

here = Path(__file__).resolve().parent
probe = runpy.run_path(str(here / "compare-salami-gnss.py"))
gps = probe["load_helper"](here.parent / "salami-gnss.py")


class ProbeTests(unittest.TestCase):
    def setUp(self):
        self.stats = probe["Statistics"]()

    def test_dual_frequency_and_search(self):
        def row(sv, status, mask=0x9b):
            return probe["EXPANDED"].pack(mask, 1, sv, 1, status, 1, 0, 0, 29, 0)

        rows = row(1, 3) * 2 + row(2, 2) + row(3, 3, 3)
        self.stats.satellite_info({17: b"\4" + rows, 18: struct.pack("<BQQQQ", 4, 1, 8, 1, 1)})
        self.assertEqual(self.stats.hist, {1: 1})
        self.assertEqual(self.stats.searching, {"GPS": 1})
        self.assertEqual(self.stats.nonzero_cn, {"GPS": 3})
        self.assertEqual(self.stats.bands, {"L1CA": 1, "L5Q": 1})
        self.assertEqual(self.stats.counts["track_rows"], 2)
        self.stats.satellite_info({1: b"\0"})
        self.assertEqual(self.stats.hist, {1: 1})
        self.assertEqual(self.stats.counts["no_list"], 1)

    def test_satellite_time_and_validity(self):
        prefix = probe["MEAS_PREFIX"]

        def measurement(valid, bits):
            return prefix.pack(1, 0, 3, 0, 0, 1, valid, bits, 280).ljust(90, b"\0")

        self.stats.measurement({0x1b: b"\1" + measurement(0, 4), 0x2e: b"\1" + measurement(4, 4),
                                0x1a: bytes(13) + struct.pack("<I", 2)})
        self.assertEqual(self.stats.measurements["known_ms"], 1)
        self.assertEqual(self.stats.measurements["known_ms_reported"], 1)
        self.assertEqual(self.stats.measurements["track_rows"], 2)
        self.assertEqual(self.stats.measurement_sources, {2: 1})
        self.stats.measurement({0x1b: b"\1"})
        self.assertEqual(self.stats.measurements["unknown_layout"], 1)

    def test_search_by_signal_and_missing_mask(self):
        row = probe["EXPANDED"].pack(0x8b, 6, 201, 1, 2, 0, 0, 0, 21.5, 0)
        fields = {17: b"\3" + row * 3, 18: struct.pack("<BQQQ", 3, 0x200, 0x400, 0x81000)}
        self.stats.satellite_info(fields)
        self.assertEqual(self.stats.hist, {0: 1})
        self.assertEqual(self.stats.sv_signals["BDS/B1I"]["search"], 1)
        self.assertEqual(self.stats.sv_signals["BDS/B1C"]["peak_cn"], 21.5)
        self.assertEqual(self.stats.sv_signals["BDS/B2aI+B2aQ"]["listed"], 1)
        self.assertFalse(self.stats.bands)
        for mask in (b"", b"\1" + bytes(8)):
            self.stats.satellite_info({17: b"\3" + row * 3, 18: mask})
        self.assertEqual(self.stats.sv_signals["BDS/unspecified"]["search"], 6)
        self.assertEqual(self.stats.counts["misaligned_masks"], 1)
        self.assertEqual(self.stats.counts["missing_masks"], 1)

    def test_zero_measurements_and_fresh_timing(self):
        msg = {3: struct.pack("<I", 1), 0x1e: struct.pack("<Q", 8)}
        self.stats.measurement(msg)
        expected = self.stats.meas_signals["GPS/L5Q"]
        self.assertEqual(expected, {"reports": 1})
        flags = 0x08000004
        rows = [probe["MEAS_PREFIX"].pack(1, 0, 3, 0, 0, 1, valid, flags, 287).ljust(90, b"\0")
                for valid in (flags, 4, 0)]
        self.stats.measurement({**msg, 0x1b: b"\3" + b"".join(rows)})
        self.assertEqual(expected["fresh_known_ms"], 1)
        self.assertEqual(expected["track"], 3)
        self.assertEqual(expected["peak_cn"], 28.7)
        self.stats.measurement({3: struct.pack("<I", 6), 0x1e: bytes(8)})
        self.assertIn("BDS/unspecified", self.stats.meas_signals)

    def test_rf_group_never_implies_a_satellite(self):
        rf = struct.pack("<HHi", 112, 113, 3800)
        self.stats.observe(0xce, {0x12: rf, 0x16: rf, 0x18: rf, 0x19: rf}, gps)
        for group in ("BDS_B1", "BDS_B2", "L5", "GAL_E5a"):
            self.assertEqual(self.stats.summary()["min_max"][group + "_bp"], [112, 113])
        self.assertFalse(self.stats.sv_signals)
        self.assertFalse(self.stats.meas_signals)

    def test_optional_indicators_and_private_fields(self):
        fields = {0x1c: b"SECRET", 0x1d: b"SECRET", 0x23: b"SECRET", 0x24: b"SECRET",
                  0x2f: struct.pack("<I", 0b10111), 0x12: struct.pack("<I", 2)}
        self.stats.observe(0xe6, fields, gps)
        result = self.stats.summary()
        self.assertNotIn("SECRET", str(result))
        self.assertEqual(result["min_max"], {"xtra_GPS": [4, 4]})
        self.assertNotIn("engine_jammed_band_count", result["min_max"])
        self.stats.observe(0x86, {0x3f: bytes(8)}, gps)
        self.assertEqual(self.stats.summary()["min_max"]["meas_jammed_band_count"], [0, 0])
        self.assertFalse(self.stats.agc_status)

    def test_profiles(self):
        msg = gps.field(1, "B", 97) + gps.field(18, "I", 1) + gps.field(19, "I", 1000)
        opts = SimpleNamespace(full_power=False, final_only=False)
        self.assertEqual(probe["tracking_request"](gps, msg, opts), msg)
        opts.final_only = True
        f = gps.unpack(probe["tracking_request"](gps, msg, opts))
        self.assertEqual([gps.value(f, i, "I") for i in (18, 21, 22)], [2, 2, 1000])
        self.assertNotIn(0x1a, f)
        opts.full_power = True
        f = gps.unpack(probe["tracking_request"](gps, msg, opts))
        self.assertEqual(struct.unpack("<II", f[0x1a]), (1, 0))

    def test_timeout_cleanup(self):
        requests = []
        sock = Mock()

        class Fake:
            def __init__(self):
                self.sock = sock
                self.lock_state = gps.ALL

            def lock(self):
                return self.lock_state

            def set_lock(self, state):
                self.lock_state = state
                requests.append(("lock", state))

            def request(self, msg, data, wait):
                requests.append((msg, gps.unpack(data)))
                if msg == 0x22:
                    raise TimeoutError

            register = gps.Loc.register

        follow = gps.follow
        args = SimpleNamespace(full_power=False, final_only=True, seconds=10,
                               config=False, measurements=True, engine=True)
        with patch.object(gps, "Loc", Fake), patch.object(gps, "auto_assist"), patch.object(gps.signal, "signal"):
            with self.assertRaises(TimeoutError):
                probe["monitor"](gps, self.stats, args)
        self.assertEqual([n for n, _ in requests], [0x21, 0x88, "lock", 0x22, 0x23, "lock", 0x88])
        self.assertEqual(requests[-2], ("lock", gps.ALL))
        self.assertEqual(gps.value(requests[-1][1], 16, "Q"), 0)
        sock.close.assert_called_once()
        self.assertIs(gps.follow, follow)

    def test_idle_check_allows_simless_and_rejects_busy(self):
        fake_sock = Mock()
        fake_sock.__enter__ = Mock(return_value=fake_sock)
        fake_sock.__exit__ = Mock(return_value=False)

        def run_case(loc_val, calls_val):
            def fake_check_output(cmd, **kwargs):
                if cmd[0] == "mmcli":
                    return '{"modem-list": ["/org/freedesktop/ModemManager1/Modem/0"]}'
                if cmd[-1] == "Enabled":
                    return loc_val + "\n"
                if cmd[-1] == "Calls":
                    return calls_val + "\n"
                raise AssertionError(f"Unexpected cmd: {cmd}")

            module = runpy.run_path(str(here / "compare-salami-gnss.py"))
            with patch.object(module["Path"], "read_bytes", return_value=b"oneplus,salami\0qcom,sm8550\0"), \
                    patch.dict(module["main"].__globals__, {
                        "load_helper": Mock(return_value=gps),
                        "monitor": Mock(return_value=0),
                    }), \
                    patch.object(module["socket"], "socket", return_value=fake_sock), \
                    patch.object(module["signal"], "signal"), \
                    patch.object(module["subprocess"], "check_output", side_effect=fake_check_output), \
                    patch("sys.argv", ["compare-salami-gnss.py", "--config"]):
                return module["main"]()

        self.assertEqual(run_case("u 0", "ao 0"), 0)
        self.assertEqual(run_case("u 9", "ao 0"), 0)
        with self.assertRaises(RuntimeError):
            run_case("u 13", "ao 0")
        with self.assertRaises(RuntimeError):
            run_case("u 0", "ao 1")


if __name__ == "__main__":
    unittest.main()
