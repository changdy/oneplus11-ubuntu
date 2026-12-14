#!/usr/bin/env python3
"""Exercise the Salami SMS centre comparison without a modem or a SIM."""
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path
import runpy
from unittest.mock import patch

probe = runpy.run_path(str(Path(__file__).with_name("check-salami-smsc.py")))
smsp = probe["smsp_address"]
wms = probe["wms_address"]
record = bytes.fromhex("ff" * 12 + "fd" + "ff" * 12 + "04 91 68 21 f3" + "ff" * 10)
field = len(record).to_bytes(2, "little") + record
address = b"145\x06+86123"
assert smsp(field) == wms(address) == (145, "86123")
assert smsp(b"\x1c\x00" + b"\xff" * 28) is None
assert smsp(b"\x1c\x00" + record[12:].replace(b"\xf3", b"\x43")) == (145, "861234")
for decode, data in ((wms, b""), (wms, address[:-1]), (smsp, field[1:]),
                     (smsp, field.replace(b"\x04\x91", b"\x0c\x91")),
                     (smsp, field.replace(b"\x21", b"\xff"))):
    try:
        decode(data)
    except ValueError:
        continue
    raise AssertionError("accepted malformed SMSC")


def request(sock, endpoint, txn, message, payload=b""):
    if endpoint == 5:
        assert message == 0x34 and not payload
        return {1: address}
    assert endpoint == 11 and message == 0x21
    assert payload == bytes.fromhex("01 0200 0000 02 0700 426f 04 003f ff7f 03 0400 0100 0000")
    return {0x11: current}


qmi = {"qrtr_endpoint": lambda listing, service, node: service, "request": request}
with patch("subprocess.check_output"), patch("socket.socket"), patch("socket.AF_QIPCRTR", 42, create=True):
    for current, expected in ((field, 0), (field.replace(b"\xf3", b"\xf4"), 1),
                              (b"\x1c\x00" + b"\xff" * 28, 2)):
        out = StringIO()
        with redirect_stdout(out):
            assert probe["compare"](qmi) == expected
        assert "86123" not in out.getvalue() and "86124" not in out.getvalue()
print("PASS EF_SMSP and WMS: odd/even digits, invalid fields, fixed reads, equal/different/absent, redaction")
