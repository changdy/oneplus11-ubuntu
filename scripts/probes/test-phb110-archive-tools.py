#!/usr/bin/env python3
"""Offline regressions for archived boot inventories and USB transfer checks."""
import hashlib
import io
from pathlib import Path
import runpy
import subprocess
import sys
import tarfile
import unittest


HERE = Path(__file__).resolve().parent
usb = runpy.run_path(str(HERE / "check-phb110-usb-transfer.py"))


class TransferTest(unittest.TestCase):
    sent = bytes(range(256)) * 4
    status = b"sample-boot\nconfigured\nhigh-speed\n7\n"

    def check(self, reply, mode, previous=None):
        sent = b"" if mode == "download" else self.sent
        return usb["verify"](reply, sent, b"sample-boot", b"high-speed", mode, previous, len(self.sent))

    def test_remote_commands(self):
        # Execute only the generated payload command. Substitute both USB state reads.
        for mode in ("echo", "hash", "upload", "download"):
            with self.subTest(mode=mode):
                cmd = usb["command"](mode, len(self.sent))
                self.assertEqual(cmd.count(usb["STATE"]), 2)
                cmd = cmd.replace(usb["STATE"], "printf 'sample-boot\\nconfigured\\nhigh-speed\\n7\\n'")
                data = b"" if mode == "download" else self.sent
                reply = subprocess.run(["sh", "-ec", cmd], input=data,
                                       stdout=subprocess.PIPE, check=True).stdout
                self.assertEqual(self.check(reply, mode, b"7"), b"7")

    def test_reject_state_changes(self):
        reply = self.status + self.sent + self.status
        for before, after in ((b"sample-boot", b"other-boot"), (b"configured", b"default"),
                              (b"high-speed", b"full-speed")):
            with self.assertRaises(ValueError):
                self.check(reply.replace(before, after), "echo")
        with self.assertRaises(ValueError):
            self.check(reply, "echo", b"6")
        with self.assertRaises(ValueError):
            self.check(reply[:-2] + b"8\n", "echo")

    def test_reject_corrupt_data(self):
        digest = hashlib.sha256(self.sent)
        payload = digest.hexdigest().encode() + b"  -\n" + digest.digest() + self.sent
        for bad in (b"!" + payload[1:], payload[:-1], payload[:-1] + b"!", payload + b"extra"):
            with self.assertRaises(ValueError):
                self.check(self.status + bad + self.status, "hash")
        with self.assertRaises(ValueError):
            self.check(self.status + self.sent[1:] + self.status, "echo")

    def test_one_way_lengths(self):
        digest = hashlib.sha256(self.sent)
        upload = digest.hexdigest().encode() + b"  -\n"
        for mode, payload in (("upload", upload + b"extra"), ("upload", b"bad\n"),
                              ("download", digest.digest() + self.sent[:-1]),
                              ("download", bytes(32) + self.sent)):
            with self.assertRaises(ValueError):
                self.check(self.status + payload + self.status, mode)


class InventoryTest(unittest.TestCase):
    def test_filtered_inventory(self):
        stream = io.BytesIO()
        with tarfile.open(mode="w", fileobj=stream) as tar:
            for name in ("./etc/fstab", "etc/systemd/system/sample.service",
                         "etc/systemd/system/secret.txt", "etc/systemd/system/../outside",
                         "etc/systemd/system/bad\tname", "home/user/private"):
                entry = tarfile.TarInfo(name)
                entry.size = 6
                tar.addfile(entry, io.BytesIO(b"sample"))
            link = tarfile.TarInfo("etc/systemd/system/alias.service")
            link.type = tarfile.SYMTYPE
            link.linkname = "sample.service"
            tar.addfile(link)
        result = subprocess.run([sys.executable, "-B", str(HERE / "phb110-boot-inventory.py"), "backup"],
                                input=stream.getvalue(), stdout=subprocess.PIPE, check=True)
        rows = [line.split("\t") for line in result.stdout.decode().splitlines()]
        self.assertEqual([row[0] for row in rows], [
            "etc/fstab", "etc/systemd/system/sample.service", "etc/systemd/system/alias.service"])
        self.assertEqual(rows[0][4:], ["file", hashlib.sha256(b"sample").hexdigest()])
        self.assertEqual(rows[2][4:], ["link", hashlib.sha256(b"sample.service").hexdigest()])


if __name__ == "__main__":
    unittest.main()
