#!/usr/bin/env python3
"""Compare the primary USIM's first EF_SMSP record with WMS. No addresses are logged."""
from pathlib import Path
import re
import runpy
import socket
import struct
import subprocess
import sys


def smsp_address(data):
    # TS 31.102, EF_SMSP. Skip the optional alpha identifier and TP destination.
    if len(data) < 30 or int.from_bytes(data[:2], "little") != len(data) - 2:
        raise ValueError("invalid EF_SMSP read length")
    params = data[-28:]
    if params[0] & 2:
        return None
    length, toa = params[13:15]
    if not 2 <= length <= 11:
        raise ValueError("invalid EF_SMSP centre length")
    digits = "".join(f"{b & 15:x}{b >> 4:x}" for b in params[15:14 + length])
    digits = digits.removesuffix("f")
    if not digits.isdecimal():
        raise ValueError("non-decimal EF_SMSP centre")
    return toa, digits


def wms_address(data):
    if len(data) < 5 or data[3] != len(data) - 4 or not data[:3].isdigit():
        raise ValueError("invalid WMS centre")
    if not re.fullmatch(rb"\+?[0-9]{1,20}", data[4:]):
        raise ValueError("non-decimal WMS centre")
    return int(data[:3]), data[4:].removeprefix(b"+").decode("ascii")


def compare(qmi):
    listing = subprocess.check_output(["qrtr-lookup"], text=True, timeout=10)
    wms = qmi["qrtr_endpoint"](listing, 5, 0)
    uim = qmi["qrtr_endpoint"](listing, 11, 0)
    with socket.socket(socket.AF_QIPCRTR, socket.SOCK_DGRAM) as sock:
        centre = wms_address(qmi["request"](sock, wms, 1, 0x0034).get(1, b""))
    print("WMS centre present, international China format:", centre[0] == 145 and centre[1].startswith("86"))
    # QMI UIM Read Record. Primary GW session, MF/ADF_USIM/EF_SMSP, first full record.
    payload = (struct.pack("<BHBB", 1, 2, 0, 0)
               + struct.pack("<BHHBHH", 2, 7, 0x6F42, 4, 0x3F00, 0x7FFF)
               + struct.pack("<BHHH", 3, 4, 1, 0))
    with socket.socket(socket.AF_QIPCRTR, socket.SOCK_DGRAM) as sock:
        fields = qmi["request"](sock, uim, 2, 0x0021, payload)
    record = smsp_address(fields.get(0x11, b""))
    if record is None:
        print("EF_SMSP record 1 has no service centre")
        return 2
    print("EF_SMSP record 1 and WMS: equal type:", record[0] == centre[0],
          "equal digits:", record[1] == centre[1])
    return 0 if record == centre else 1


if __name__ == "__main__":
    try:
        if b"oneplus,salami" not in Path("/proc/device-tree/compatible").read_bytes().split(b"\0"):
            raise SystemExit("Expected OnePlus 11 (salami)")
        if __file__ == "<stdin>":
            helper = Path("/usr/lib/salami/check-ims")
        else:
            helper = Path(__file__).resolve().parents[1] / "check-salami-ims.py"
        sys.exit(compare(runpy.run_path(str(helper))))
    except (OSError, ValueError, subprocess.SubprocessError, struct.error) as exc:
        print(f"Comparison unavailable: {exc}", file=sys.stderr)
        sys.exit(2)
