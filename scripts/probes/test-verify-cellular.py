#!/usr/bin/env python3
"""Regression checks for the interface-bound cellular HTTPS probe, with no network."""
import io
import json
from pathlib import Path
import runpy
import socket
import unittest
from unittest.mock import MagicMock, patch

verify = runpy.run_path(str(Path(__file__).resolve().parents[1] / "verify-cellular.py"))["verify_https"]
V4, V6 = "192.0.2.3", "2001:db8::3"
IFACE = "qmapmux0.1"


class CellularTest(unittest.TestCase):
    def sample(self, addresses, source, route=IFACE, counters=(1, 2, 3, 4), fail_v4=False):
        family = socket.AF_INET6 if ":" in source else socket.AF_INET

        def lookup(host, port, af, kind):
            if fail_v4 and af == socket.AF_INET:
                raise socket.gaierror()
            self.assertEqual(af, family)
            endpoint = ("2001:db8::2", port, 0, 0) if af == socket.AF_INET6 else ("192.0.2.2", port)
            return [(af, kind, 0, "", endpoint)]

        def command(*args):
            if "address" in args:
                self.assertEqual(args[-2:], ("dev", IFACE))
                return json.dumps([{"addr_info": addresses}])
            self.assertEqual(args[2], "-6" if family == socket.AF_INET6 else "-4")
            self.assertEqual(args[-2:], ("oif", IFACE))
            return json.dumps([{"dev": route}])

        tls_context = MagicMock()
        tls = tls_context.wrap_socket.return_value.__enter__.return_value
        tls.makefile.return_value.__enter__.return_value = io.BytesIO(b"HTTP/1.1 204 OK\r\n")
        with patch.dict(verify.__globals__, command=command, TARGETS=[("example.org", "/")]), \
                patch("socket.getaddrinfo", side_effect=lookup), patch("socket.socket") as connect, \
                patch("ssl.create_default_context", return_value=tls_context), \
                patch.object(Path, "read_text", side_effect=map(str, counters)):
            stream = connect.return_value.__enter__.return_value
            stream.getsockname.return_value = (source, 1234)
            verify(IFACE)
            connect.assert_called_once_with(family, socket.SOCK_STREAM)
            stream.setsockopt.assert_called_once_with(socket.SOL_SOCKET, socket.SO_BINDTODEVICE,
                                                      IFACE.encode() + b"\0")
            tls_context.wrap_socket.assert_called_once_with(stream, server_hostname="example.org")

    def test_single_stack(self):
        for address in (V4, V6):
            with self.subTest(address=address):
                self.sample([dict(scope="global", local=address)], address)

    def test_dual_stack(self):
        self.sample([dict(scope="global", local=addr) for addr in (V4, V6)], V6, fail_v4=True)

    def test_reject_bad_source_route_and_stale_counters(self):
        for options in (dict(source="2001:db8::5"), dict(source=V6, route="wlp1s0"),
                        dict(source=V6, counters=(1, 2, 1, 4)), dict(source=V6, counters=(1, 2, 3, 2))):
            with self.subTest(options=options), self.assertRaisesRegex(RuntimeError, "interface-bound"):
                self.sample([dict(scope="global", local=V6)], **options)

    def test_unusable_addresses(self):
        with self.assertRaisesRegex(RuntimeError, "No usable"):
            self.sample([dict(scope="link", local="fe80::1"), dict(scope="global", local=V6, tentative=True),
                         dict(scope="global", local=V4, dadfailed=True)], V6)


if __name__ == "__main__":
    unittest.main()
