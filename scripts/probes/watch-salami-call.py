#!/usr/bin/env python3
"""Observe outgoing call states and release codes. Never dial or change a call."""

import argparse
from pathlib import Path
import runpy
import socket
import struct
import subprocess
import time


# QMI VOICE v02, All Call Status (0x2e) and Get All Call Info (0x2f).
# Tags differ between the two. Ignore party numbers, names and free text.
ALL_STATUS = 0x2E
GET_ALL = 0x2F
STATES = ("unknown", "origination", "incoming", "conversation", "cc-in-progress",
          "alerting", "hold", "waiting", "disconnecting", "end", "setup")
ALERT = {0: "local", 1: "remote"}


def records(data, fmt):
    layout = struct.Struct(fmt)
    if not data or len(data) != 1 + data[0] * layout.size:
        raise ValueError("invalid VOICE array length")
    return layout.iter_unpack(data[1:])


def decode_calls(message, fields):
    if message == ALL_STATUS:
        info, alert, reason, fail = 1, 0x12, 0x14, 0x2A
        if info not in fields:
            raise ValueError("missing VOICE status")
    elif message == GET_ALL:
        info, alert, reason, fail = 0x10, 0x13, 0x18, None
    else:
        raise ValueError("unexpected VOICE message")
    calls = {}
    for cid, state, kind, direction, mode, _, _ in records(fields.get(info, b"\0"), "<7B"):
        if cid in calls:
            raise ValueError("duplicate call id")
        calls[cid] = dict(state=STATES[state] if state < len(STATES) else state,
                          type=kind, direction=direction, mode=mode)
    for tag, key, fmt in ((alert, "alert", "<BB"), (reason, "end_reason", "<BH"),
                          (fail, "orig_fail", "<BH")):
        if tag is not None and tag in fields:
            for cid, value in records(fields[tag], fmt):
                if cid in calls:
                    calls[cid][key] = ALERT.get(value, value) if tag == alert else value
    return calls


# The installed December 5 check-ims has request() but no packets().
def packets(sock, endpoint, deadline, header):
    while (remaining := deadline - time.monotonic()) > 0:
        sock.settimeout(remaining)
        try:
            data, peer = sock.recvfrom(65536)
        except TimeoutError:
            return
        if peer != endpoint or len(data) < header.size:
            continue
        flags, rx_transaction, rx_message, length = header.unpack_from(data)
        yield flags, rx_transaction, rx_message, length, data[header.size:]


def observe(seconds, ready=None):
    helper = Path("/usr/lib/salami/check-ims")
    if not helper.exists():
        helper = Path(__file__).resolve().parents[1] / "check-salami-ims.py"
    qmi = runpy.run_path(str(helper))
    listing = subprocess.check_output(["qrtr-lookup"], text=True, timeout=8)
    endpoint = qmi["qrtr_endpoint"](listing, 9, 0)
    with socket.socket(socket.AF_QIPCRTR, socket.SOCK_DGRAM) as sock:
        qmi["request"](sock, endpoint, 1, 3, struct.pack("<BHB", 0x13, 1, 1))
        if decode_calls(GET_ALL, qmi["request"](sock, endpoint, 2, GET_ALL)):
            raise RuntimeError("VOICE already has a call")
        start = time.monotonic()
        print("VOICE idle, notifications enabled on observer socket", flush=True)
        if ready:
            ready()
        previous = {}
        picked = None
        tx = 2
        until = start + seconds
        while time.monotonic() < until:
            tx += 1
            sock.sendto(qmi["QMI_HEADER"].pack(0, tx, GET_ALL, 0), endpoint)
            deadline = min(until, time.monotonic() + 0.6)
            for flags, tid, msg, size, data in packets(sock, endpoint, deadline, qmi["QMI_HEADER"]):
                if (flags, msg) != (4, ALL_STATUS) and (flags, tid, msg) != (2, tx, GET_ALL):
                    continue
                try:
                    if len(data) != size:
                        raise ValueError("length")
                    fields = qmi["decode_tlvs"](data)
                    if msg == GET_ALL and fields.get(2) != bytes(4):
                        continue
                    calls = decode_calls(msg, fields)
                except ValueError:
                    print("ignored malformed VOICE packet", flush=True)
                    continue
                outgoing = {cid: call for cid, call in calls.items() if call["direction"] == 1}
                if picked is None and len(outgoing) == 1:
                    picked, = outgoing
                if picked not in outgoing:
                    continue
                call = outgoing[picked]
                if call != previous.get(msg):
                    previous[msg] = call
                    source = "ind" if msg == ALL_STATUS else "poll"
                    text = " ".join(f"{k}={v}" for k, v in call.items())
                    print(f"+{time.monotonic()-start:.3f} {source} id={picked} {text}", flush=True)
                if call["state"] == "end":
                    print("end tags", " ".join(f"{k:02x}" for k in sorted(fields)), flush=True)
                    return


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--seconds", type=int, choices=range(1, 181), metavar="1..180", default=45)
    observe(parser.parse_args().seconds)
