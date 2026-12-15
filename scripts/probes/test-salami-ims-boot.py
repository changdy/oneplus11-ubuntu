#!/usr/bin/env python3
"""Offline decision tests. No system bus, modem, service or real timer is used."""
from contextlib import redirect_stdout
import importlib.util
from io import StringIO
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

path = Path(__file__).resolve().parents[1] / "salami-ims-boot.py"
spec = importlib.util.spec_from_file_location("ims_boot", path)
ims = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ims)
MODEM = "/org/freedesktop/ModemManager1/Modem/0"
FAILED = """registration: unregistered
IMS data session: inactive
IMS service setting: not reported
IMS voice setting: enabled
voice service: not reported
SMS service: not reported"""


class Boot(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.ready = Path(tmp.name) / "ready"
        self.ready.touch()
        self.clock = 80
        self.changes = {}
        self.calls = []
        self.retries = 0
        self.error = "Failed to connect: internal error: call-already-present"
        self.snapshots = [FAILED, FAILED, "registration: registered"]
        self.invocations = {ims.VOICE: "1" * 32, ims.MODEM: "2" * 32}
        self.modem = MODEM
        self.modem_list = None
        self.state = "connected"
        self.bus = "ao 0"
        self.fail = ""
        self.no_restart = False
        substitutions = (
            patch.object(ims, "READY", self.ready),
            patch.object(ims, "ONCE", self.ready.with_name("checked")),
            patch.object(ims, "command", self.command),
            patch.object(ims.time, "sleep", self.sleep),
            patch.object(ims.time, "clock_gettime", lambda _: self.clock),
            patch.object(Path, "exists", self.exists()),
        )
        for p in substitutions:
            p.start()
            self.addCleanup(p.stop)

    def exists(self):
        original = Path.exists
        self.shutdown = False
        return lambda p: self.shutdown if str(p) == "/run/systemd/shutdown/scheduled" else original(p)

    def sleep(self, seconds):
        self.clock += seconds
        if seconds in self.changes:
            self.changes[seconds]()

    def command(self, *args, timeout=6):
        self.calls.append(args)
        if args[0] == self.fail:
            raise subprocess.TimeoutExpired("private data", timeout)
        if args[:2] == ("systemctl", "show"):
            return ("ActiveState=active\nSubState=running\nMainPID=17\nInvocationID="
                    + self.invocations[args[2]])
        if args[0] == "journalctl":
            self.assertIn("-b", args)
            self.assertIn("_SYSTEMD_UNIT=81voltd.service", args)
            self.assertIn("_SYSTEMD_INVOCATION_ID=" + "1" * 32, args)
            return self.error
        if args[0] == "/usr/bin/python3":
            self.assertEqual(args[-2:], ("--pdp", "--settings"))
            return self.snapshots.pop(0) if self.snapshots else FAILED
        if args[:2] == ("mmcli", "-L"):
            return self.modem_list or '{"modem-list":["%s"]}' % self.modem
        if args[:2] == ("mmcli", "-m"):
            self.assertEqual(args[2], self.modem)
            return '{"modem":{"generic":{"state":"%s"}}}' % self.state
        if args[0] == "busctl":
            self.assertEqual(args[-3:], (self.modem, ims.MM + ".Modem.Voice", "Calls"))
            return self.bus
        self.assertEqual(args, ("systemctl", "--no-block", "--job-mode=fail",
                                "try-restart", ims.VOICE))
        self.assertEqual(self.calls[-2][0], "busctl")
        self.retries += 1
        if not self.no_restart:
            self.invocations[ims.VOICE] = "3" * 32
        return ""

    def run_boot(self, retries=0, message=None):
        with redirect_stdout(StringIO()) as stream:
            ims.main()
            previous = len(self.calls)
            ims.main()
        self.assertEqual(previous, len(self.calls))
        self.assertEqual(retries, self.retries)
        self.assertNotIn("private data", stream.getvalue())
        if message:
            self.assertIn(message, stream.getvalue())

    def test_collision(self):
        self.run_boot(1, "registered after retry")
        self.assertEqual(self.clock, 80 + 20 + 35 + 12)

    def test_healthy(self):
        self.snapshots = ["registration: registered"]
        self.run_boot(message="registered without retry")
        self.assertNotIn("journalctl", [x[0] for x in self.calls])

    def test_recovers_by_itself(self):
        self.snapshots = [FAILED, "registration: registered"]
        self.run_boot(message="registered during grace period")

    def test_unrelated_error(self):
        self.error = "Failed to connect: timeout\nignoring call-already-present"
        self.run_boot(message="no matching connection failure")

    def test_still_failing(self):
        self.snapshots = []
        self.run_boot(1, "retry limit reached")

    def test_restart_job_not_executed(self):
        self.no_restart = True
        self.run_boot(1, "retry limit reached")

    def test_no_marker(self):
        self.ready.unlink()
        self.run_boot()

    def test_beyond_boot_window(self):
        self.clock = 270
        self.run_boot()

    def test_changed_modem(self):
        self.changes[35] = lambda: setattr(self, "modem", MODEM[:-1] + "1")
        self.run_boot()

    def test_during_shutdown(self):
        self.changes[35] = lambda: setattr(self, "shutdown", True)
        self.run_boot()

    def test_call_appears(self):
        self.changes[35] = lambda: setattr(self, "bus", 'ao 1 "/call"')
        self.run_boot()

    def test_call_already_open(self):
        self.bus = 'ao 1 "/call"'
        self.run_boot()

    def test_other_modems(self):
        self.modem_list = '{"modem-list":["%s","%s1"]}' % (MODEM, MODEM)
        self.run_boot()

    def test_no_modem(self):
        self.modem_list = '{"modem-list":[]}'
        self.run_boot()

    def test_modem_not_registered(self):
        self.state = "searching"
        self.run_boot()

    def test_modem_manager_replaced(self):
        self.changes[35] = lambda: self.invocations.update({ims.MODEM: "5" * 32})
        self.run_boot()

    def test_service_replaced(self):
        self.changes[20] = lambda: self.invocations.update({ims.VOICE: "4" * 32})
        self.run_boot()

    def test_missing_invocation(self):
        self.invocations[ims.VOICE] = "0" * 32
        self.run_boot()


def protect(value):
    def test(self):
        self.snapshots = [FAILED, value]
        self.run_boot()
    return test


for name, sample in {
    "registering": FAILED.replace("unregistered", "registering"),
    "limited": FAILED.replace("unregistered", "limited"),
    "data_up": FAILED.replace("inactive", "active"),
    "data_unknown": FAILED.replace("inactive", "not reported"),
    "policy_off": FAILED.replace("setting: not reported", "setting: disabled"),
    "voice_off": FAILED.replace("enabled", "disabled"),
    "voice_ready": FAILED.replace("voice service: not reported", "voice service: available"),
    "sms_ready": FAILED.replace("SMS service: not reported", "SMS service: available"),
    "empty": "",
    "duplicate": FAILED + "\nregistration: unregistered",
    "incomplete": "registration: unregistered",
}.items():
    setattr(Boot, "test_" + name, protect(sample))


def failure(name):
    def test(self):
        self.fail = name
        self.run_boot(message="stopped on busy or unavailable state")
    return test


for program in ("systemctl", "journalctl", "mmcli", "busctl", "/usr/bin/python3"):
    setattr(Boot, "test_timeout_" + Path(program).name, failure(program))


if __name__ == "__main__":
    unittest.main()
