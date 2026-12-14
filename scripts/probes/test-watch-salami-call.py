"""Synthetic QMI VOICE messages only. No device or call needed."""

from pathlib import Path
from runpy import run_path
import struct
import time
import unittest
from unittest.mock import Mock

watch = run_path(str(Path(__file__).with_name("watch-salami-call.py")))
decode = watch["decode_calls"]


class VoiceStatus(unittest.TestCase):
    def test_local_alert_and_rejected(self):
        fields = {1: bytes([1, 1, 9, 2, 1, 4, 0, 0]), 0x12: bytes([1, 1, 0]),
                  0x14: bytes([1, 1, 149, 0]), 0x10: b"private", 0x38: b"unknown"}
        self.assertEqual(decode(0x2E, fields)[1], dict(state="end", type=2, direction=1, mode=4,
                                                  alert="local", end_reason=149))

    def test_packets_ignore_other_senders_and_short_headers(self):
        sock = Mock()
        peer = (0, 71)
        header = struct.Struct("<BHHH")
        data = header.pack(4, 1, 0x2E, 2) + b"ok"
        sock.recvfrom.side_effect = [(data, (1, 71)), (b"short", peer), (data, peer), TimeoutError()]
        result = list(watch["packets"](sock, peer, time.monotonic() + 5, header))
        self.assertEqual(result, [(4, 1, 0x2E, 2, b"ok")])

    def test_alert_tags_differ_and_number_is_ignored(self):
        info = bytes([1, 7, 5, 2, 1, 4, 0, 0])
        remote = bytes([1, 7, 1])
        ind = decode(0x2E, {1: info, 0x10: b"private", 0x12: remote})
        poll = decode(0x2F, {0x10: info, 0x11: b"private", 0x13: remote})
        self.assertEqual(ind, poll)
        self.assertEqual(ind[7], dict(state="alerting", type=2, direction=1, mode=4, alert="remote"))

    def test_little_endian_reasons_by_id(self):
        info = bytes([2, 5, 9, 2, 1, 4, 0, 0, 6, 9, 2, 2, 4, 0, 0])
        causes = bytes([2, 6, 12, 0, 5, 53, 1])
        for msg, itag, ctag in ((0x2E, 1, 0x14), (0x2F, 0x10, 0x18)):
            result = decode(msg, {itag: info, ctag: causes})
            self.assertEqual(result[5]["end_reason"], 309)
            self.assertEqual(result[6]["end_reason"], 12)
        self.assertEqual(decode(0x2E, {1: info, 0x2A: causes})[5]["orig_fail"], 309)

    def test_idle_and_invalid(self):
        self.assertEqual(decode(0x2F, {2: bytes(4)}), {})
        for fields in ({}, {1: bytes([1])}, {1: bytes(1), 0x14: bytes([1, 1, 2])}):
            with self.assertRaises(ValueError):
                decode(0x2E, fields)


if __name__ == "__main__":
    unittest.main()
