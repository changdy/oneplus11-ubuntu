#!/usr/bin/env python3
"""Offline PHB110 GNSS protocol, privacy and teardown checks."""
import importlib.util
from pathlib import Path
import struct
import unittest
from unittest.mock import Mock, patch

spec = importlib.util.spec_from_file_location("gnss", Path(__file__).resolve().parents[1] / "salami-gnss.py")
gps = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gps)


def report():
    return gps.unpack(gps.field(1, "I", 0) + gps.field(2, "B", gps.SESSION) +
                      gps.field(16, "d", -12.5) + gps.field(17, "d", 34.75) +
                      gps.field(0x23, "I", 1) + gps.field(0x25, "Q", 1704067200000) +
                      gps.field(0x2C, "BHHHH", 4, 1, 2, 3, 4) + gps.field(0x24, "fff", 2, 1.2, 1))


class Fake:
    def __init__(self, state, fail=None):
        self.state = state
        self.fail = fail
        self.calls = []

    register = gps.Loc.register

    def request(self, msg, data, wait):
        self.calls.append((msg, gps.unpack(data)))
        if msg == self.fail:
            raise TimeoutError

    def set_lock(self, state):
        self.calls.append(("lock", state))
        self.state = state

    def lock(self):
        return self.state


class Gnss(unittest.TestCase):
    def test_reply_and_indication_in_either_order(self):
        for reverse in (False, True):
            loc = gps.Loc.__new__(gps.Loc)
            loc.tx, loc.sock, loc.peer = 0, Mock(), (0, 141)
            result = (2, 1, 0x3B, {2: bytes(4)})
            event = (4, 0, 0x3B, {1: bytes(4), 16: struct.pack("<I", gps.ALL)})
            # Ignore a stale transaction and an unrelated position event.
            valid = [event, result] if reverse else [result, event]
            loc.receive = Mock(side_effect=[(2, 99, 0x3B, {}), (4, 0, 0x24, {}), *valid])
            self.assertEqual(loc.lock(), gps.ALL)
            self.assertEqual(loc.receive.call_count, 4)

    def test_assistance_cache_and_time_sync(self):
        loc = Mock()
        with patch.object(gps.subprocess, "check_output", return_value="no\n"):
            with self.assertRaisesRegex(RuntimeError, "synchronization"):
                gps.assist(loc)
        loc.register.assert_not_called()
        loc.request.side_effect = [None, {16: struct.pack("<QH", 1704067200, 168)}]
        with patch.object(gps.subprocess, "check_output", return_value="yes\n"), \
                patch.object(gps.time, "time", return_value=1704067500), patch("builtins.print"):
            self.assertEqual(gps.assist(loc), 0)
        self.assertEqual([c.args[0] for c in loc.request.call_args_list], [0x38, 0x37])

    def test_unrecognized_xtra_server_is_never_contacted(self):
        loc = Mock()
        host = b"https://path1.xtracloud.net.example.org/xtra3Mgrbej.bin"
        server = struct.pack("<I10xBB", 4, 1, len(host)) + host
        loc.request.side_effect = [None, {16: bytes(10)}, {2: server}]
        with patch.object(gps.subprocess, "check_output", return_value="yes\n"), \
                patch("http.client.HTTPSConnection") as connection, patch("ssl.create_default_context"):
            with self.assertRaisesRegex(RuntimeError, "No XTRA download"):
                gps.assist(loc)
            connection.assert_not_called()

    def test_parent_disconnected(self):
        modem = Fake(gps.ALL)
        with patch.object(gps.select, "select", return_value=([gps.sys.stdin], [], [])), \
                patch.object(gps.signal, "signal"), patch("builtins.print") as output:
            gps.session(modem, None)
        output.assert_called_once_with("READY", flush=True)
        self.assertEqual(modem.state, gps.ALL)
        self.assertEqual([x[0] for x in modem.calls][-2:], [0x23, "lock"])

    def test_gga_rmc(self):
        ok, gga, rmc = gps.nmea(report(), 1704067200)
        self.assertTrue(ok)
        self.assertIn("GPGGA,000000.000,1230.00000,S,03445.00000,E,1,04,1.2,", gga)
        self.assertIn("GPRMC,000000.000,A,1230.00000,S,03445.00000,E,,,010124", rmc)
        for line in (gga, rmc):
            body, check = line[1:].split("*")
            crc = 0
            for ch in body:
                crc ^= ord(ch)
            self.assertEqual(check, f"{crc:02X}")
        self.assertEqual(gps.degrees(12.999999999, 2), "1300.00000")

    def test_no_intermediate_or_stale_coordinates(self):
        for k, v in ((1, struct.pack("<I", 1)), (0x23, bytes([2, 0, 0, 0])), (0x25, bytes(8)),
                     (16, struct.pack("<d", float("nan"))), (17, struct.pack("<d", 220))):
            f = report()
            f[k] = v
            ok, gga, rmc = gps.nmea(f, 1704067200)
            self.assertFalse(ok)
            self.assertIn(",,,,,0,00,", gga)
            self.assertIn(",V,", rmc)
            self.assertNotIn("1230.", gga + rmc)
        self.assertIsNone(gps.nmea({2: b"x"}, 0))

    def test_expanded_satellites(self):
        for status, mask, expected in ((2, 136, (0, 0)), (3, 8, (1, 0)), (3, 136, (1, 33))):
            row = struct.pack("<IIHBIBfff", mask, 1, 5, 0, status, 0, 0, 0, 33.7)
            self.assertEqual(gps.satellites({16: b"\1" + row}), expected)
            self.assertEqual(gps.satellites({17: b"\1" + row + b"\1"}), expected)
        with self.assertRaises(ValueError):
            gps.satellites({17: b"\1"})

    def test_register_start_stop(self):
        modem = Fake(gps.ALL)
        with patch.object(gps, "follow", return_value=2), patch.object(gps.signal, "signal"):
            self.assertEqual(gps.session(modem, 25), 2)
        self.assertEqual([x[0] for x in modem.calls], [33, "lock", 34, 35, "lock"])
        self.assertEqual(modem.calls[0][1], {1: struct.pack("<Q", 3), 16: b"MM",
                                            17: struct.pack("<I", 1), 18: b"\0"})
        self.assertEqual(modem.calls[2][1][1], modem.calls[3][1][1])
        self.assertEqual(modem.state, gps.ALL)

    def test_errors_restore(self):
        for fail in (33, 34, 35):
            for state in (gps.ALL, gps.MT):
                modem = Fake(state, fail)
                with self.assertRaises(TimeoutError), patch.object(gps, "follow"), patch.object(gps.signal, "signal"):
                    gps.session(modem, 1)
                self.assertEqual(modem.state, state)
                if state == gps.MT:
                    self.assertNotIn("lock", [x[0] for x in modem.calls])

    def test_bad_tlv(self):
        for frame in (b"\1", b"\1\2\0\0", b"\1\0\0" * 2):
            with self.assertRaises(ValueError):
                gps.unpack(frame)


if __name__ == "__main__":
    unittest.main()
