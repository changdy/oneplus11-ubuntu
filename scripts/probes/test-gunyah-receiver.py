#!/usr/bin/env python3
"""Exercise the USB receiver against local, synthetic responses only."""
from pathlib import Path
import runpy
import unittest
from unittest.mock import patch

receive = runpy.run_path(str(Path(__file__).with_name("verify-gunyah-ram.py")))["receive"]
notes = "a" * 64


class Receiver(unittest.TestCase):
    def read(self, body):
        with patch("http.client.HTTPConnection") as mock:
            response = mock.return_value.getresponse.return_value
            response.status = 200
            response.read.return_value = body
            result = receive("127.0.0.1", 8080, "salami", notes, 1)
            mock.return_value.request.assert_called_once_with("GET", "/gh.txt")
            return result

    def test_valid(self):
        for flags in ("unknown", "0", "1", "2", "3", "4", "5", "6", "7"):
            body = f"GH-RAM-1 board=salami flags={flags} notes={notes}\n"
            with self.subTest(flags=flags):
                self.assertEqual(self.read(body.encode()), body)

    def test_rejected(self):
        body = f"GH-RAM-1 board=salami flags=5 notes={notes}\n"
        for bad in (body[:-1], body + "extra\n", body.replace("salami", "qemu"),
                    body.replace(notes, "b" * 64), body.replace("=5", "=8"),
                    body.replace("RAM-1", "RAM-0"), ""):
            with self.subTest(body=bad), self.assertRaises(ValueError):
                self.read(bad.encode())


if __name__ == "__main__":
    unittest.main()

