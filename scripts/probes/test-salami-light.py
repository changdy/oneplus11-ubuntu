#!/usr/bin/env python3
"""Offline evidence checks. These samples do not come from a sensor."""

import runpy
import socket
import unittest
from pathlib import Path
from unittest.mock import patch


probe = runpy.run_path(str(Path(__file__).with_name("check-salami-light.py")))
collect = probe["collect"]
Survey = probe["Survey"]


class SurveyTest(unittest.TestCase):
    def setUp(self):
        self.out = []
        self.survey = Survey(lambda line, **kwargs: self.out.append(line))

    def source(self, name, events):
        self.survey.direct([f"SSC direct {name} SUID list nonempty\n".encode(),
                            f"SSC direct source {name}\n".encode()] +
                           [f"SSC reading {name} {stamp} {value}\n".encode() for stamp, value in events])

    def test_empty_and_missing(self):
        self.survey.direct([b"SSC direct gyro SUID list empty\n", b"SSC reading gyro 2 1 2 3 status=3\n"])
        self.assertEqual(self.survey.discovery['gyro'], 'empty')
        self.assertEqual(self.survey.discovery['mag'], 'no reply')
        self.assertEqual(self.survey.summary(), 2)

    def test_usb_log_line_endings(self):
        self.survey.direct([b"SSC direct accel SUID list empty\r\n",
                            b"SSC direct ambient_light SUID list nonempty\r\n",
                            b"SSC direct source ambient_light\r\n",
                            b"SSC reading ambient_light 1 0 lux\r\n",
                            b"SSC reading ambient_light 1000000001 2 lux\r"])
        self.assertEqual(self.survey.discovery["accel"], "empty")
        self.assertEqual(self.survey.count["ambient_light"], 1)
        self.assertFalse(self.survey.pairs)
        self.survey.direct([b"SSC reading ambient_light 1000000001 2 lux\r\n"])
        self.assertIn("ambient_light", self.survey.pairs)

    def test_independent(self):
        self.source("ambient_light", [(1, "12 lux")])
        self.source("ambient_light_rear", [(2_000_000_000, "20 lux")])
        self.assertFalse(self.survey.pairs)
        self.source("gyro", [(4, "1 2 status=2"), (5, "nan 2 3 status=3"),
                             (6, "0 0 0 status=0"), (7, "0 0 0 status=2"),
                             (7, "1 2 3 status=2"), (3, "1 2 3 status=2")])
        self.survey.direct([b"SSC reading ambient_light 3000000000 24 lux\n"])
        self.assertEqual(self.survey.count["gyro"], 1)
        self.assertEqual(self.survey.summary(), 1)
        self.assertFalse(self.survey.pairs)

    def test_combined(self):
        for name in ["accel", "mag", "gyro"]:
            self.source(name, [(8, "-1 0 3e-4 status=2"), (1_000_000_008, "0 1 2 status=3")])
        self.source("proximity", [(9, "far status=3")])
        self.assertEqual(self.survey.summary(), 1)
        self.source("ambient_light", [(1, "0 lux"), (1_000_000_001, "0.01 lux")])
        self.assertEqual(self.survey.summary(), 0)

    def test_independent_results(self):
        self.source("ambient_light_rear", [(2, "5 lux"), (1_000_000_002, "6 lux")])
        self.source("accel", [(1, "0 0 9.8 status=3"), (1_000_000_001, "0 0 9.8 status=3")])
        self.source("gyro", [(1, "0 0 0 status=2")])
        self.source("proximity", [(1, "near status=1")])
        self.assertEqual(self.survey.summary(), 1)
        summary = {line.split()[0]: line for line in self.out if " discovery=" in line}
        self.assertIn("result=lux_changed", summary["ambient_light_rear"])
        self.assertIn("result=no_samples", summary["ambient_light"])
        self.assertIn("result=vector_stream", summary["accel"])
        self.assertIn("result=short_stream", summary["gyro"])
        self.assertIn("result=no_samples", summary["mag"])
        self.assertIn("result=state_received", summary["proximity"])

    def test_qmi(self):
        self.survey.qmi("accel", [b"Gyroscope sensor measurement: X=5 Y=6 Z=7\n",
                                 b"Accelerometer sensor measurement: X=-1 Y=2 Z=3 m/s\n",
                                 "Accelerometer sensor measurement: X=-1 Y=2 Z=3 m/s²\n".encode()])
        self.survey.qmi("mag", ["Magnetometer sensor measurement: X=-1 Y=2 Z=3 μT\n".encode()])
        self.survey.qmi("gyro", [b"Gyroscope sensor measurement: X=1 Y=2 Z=3 m/s\n"])
        self.survey.qmi("proximity", [b"Proximity sensor measurement: NEAR\n"])
        self.assertEqual(self.survey.count["accel"], 1)
        self.assertEqual(self.survey.count["proximity"], 1)
        self.assertEqual(self.survey.count["gyro"], 1)
        self.assertEqual(self.survey.count["mag"], 1)

    def test_registry_is_not_a_sample(self):
        self.survey.direct([b"SSC direct registry SUID list nonempty\n",
                            b"SSC direct source registry\n",
                            b"SSC direct registry default_sensors.accel data_bytes=17\n",
                            b"SSC reading registry 1200 1 2 3 status=3\n"])
        self.assertEqual(self.survey.summary(), 2)

    def test_evidence_before_shutdown(self):
        notes = []
        self.survey = Survey(lambda *a, **kw: None, record=notes.append)
        self.survey.direct([b"SSC direct worker boottime=17.123456789 s\n",
                            b"SSC direct unknown_id SUID list nonempty\n",
                            b"SSC direct registry SUID list nonempty\n",
                            b"SSC direct registry sns_irq data_bytes=0\n",
                            b"SSC direct untrusted debug details\n"])
        self.source("ambient_light", [(5, "7 lux"), (100_000_005, "9 lux"),
                                      (1_100_000_005, "7 lux"), (2_000_000_005, "4 lux")])
        self.source("ambient_light_rear", [(3_000_000_005, "2 lux")])
        self.source("gyro", [(i * 100_000_000, "0 0 0 status=2") for i in range(1, 101)])
        # No summary yet. Simulate a lost USB link halfway through the survey.
        self.assertIn("worker boottime=17.123456789 s", notes)
        self.assertIn("discovery registry nonempty", notes)
        self.assertEqual([n for n in notes if n.startswith("lux_changed")],
                         ["lux_changed ambient_light event_ns=100000005,1100000005 lux=9,7"])
        self.assertEqual(len([n for n in notes if n.startswith("first gyro ")]), 1)
        self.assertEqual(len([n for n in notes if n.startswith("vector_stream gyro ")]), 1)
        self.assertFalse(any("debug" in n or "unknown" in n or "data_bytes" in n for n in notes))

    def test_evidence_socket_unavailable(self):
        with patch.object(socket, "socket") as factory:
            output = factory.return_value.__enter__.return_value
            output.sendto.side_effect = BlockingIOError()
            self.survey = Survey(lambda *a, **kw: None, record=probe["boot_record"])
            self.source("ambient_light", [(12, "0 lux"), (1_000_000_012, "1 lux")])
            self.assertIn("ambient_light", self.survey.pairs)
            output.setblocking.assert_called_with(False)
            packet, path = output.sendto.call_args.args
            self.assertEqual(path, "/run/systemd/journal/socket")
            self.assertEqual(packet, b"SYSLOG_IDENTIFIER=salami-ssc-once\n"
                             b"MESSAGE=lux_changed ambient_light event_ns=12,1000000012 lux=0,1\n")
            output.sendto.reset_mock()
            probe["boot_record"]("line\nMESSAGE=extra")
            probe["boot_record"]("x" * 321)
            output.sendto.assert_not_called()

    def test_only_first_known_file_time(self):
        notes = []
        survey = Survey(lambda *a, **kw: None, record=notes.append)
        survey.direct([b"SSC direct file_read sns_irq boottime=22.010000000 s\n",
                       b"SSC direct file_read sns_irq boottime=23.020000000 s\n",
                       b"SSC direct file_read dae boottime=23.030000000 s\n",
                       b"SSC direct file_read arbitrary boottime=22.010000000 s\n",
                       b"SSC direct file_read vendor_config boottime=22.010000000 s extra\n"])
        self.assertEqual(notes, ["file_read sns_irq boottime=22.010000000 s",
                                 "file_read dae boottime=23.030000000 s"])
        self.assertEqual(survey.summary(), 2)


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
