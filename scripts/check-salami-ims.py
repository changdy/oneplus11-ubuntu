#!/usr/bin/env python3
"""Read Qualcomm IMS registration, voice and SMS status on the main SIM."""

import argparse
import socket
import struct
import subprocess
import sys
import time


# See libqmi data/qmi-service-imsa.json and qmi-enums-imsa.h.
# The IMSA binding must stay on the same QRTR socket as both queries.
QMI_HEADER = struct.Struct("<BHHH")
QMI_TLV = struct.Struct("<BH")
QMI_RESULT = struct.Struct("<HH")
NETWORKS = ("WLAN", "WWAN", "interworking WLAN")
REGISTRATION = ("unregistered", "registering", "registered", "limited")
SERVICE_STATUS = ("unavailable", "limited", "available")


def qrtr_endpoint(listing, service, node):
    ports = set()
    for line in listing.splitlines():
        fields = line.split()
        if len(fields) >= 5 and fields[0] == str(service) and fields[2:4] == ["0", str(node)]:
            ports.add(int(fields[4]))
    if len(ports) != 1:
        raise ValueError(f"expected one QRTR service {service} instance 0 on node {node}, found {len(ports)}")
    return node, ports.pop()


def decode_tlvs(data):
    fields = {}
    offset = 0
    while offset < len(data):
        if len(data) - offset < QMI_TLV.size:
            raise ValueError("truncated QMI TLV header")
        tag, size = QMI_TLV.unpack_from(data, offset)
        offset += QMI_TLV.size
        if offset + size > len(data) or tag in fields:
            raise ValueError("invalid QMI TLV")
        fields[tag] = data[offset:offset + size]
        offset += size
    return fields


def request(sock, endpoint, transaction, message, payload=b""):
    sock.sendto(QMI_HEADER.pack(0, transaction, message, len(payload)) + payload, endpoint)
    deadline = time.monotonic() + 5
    while (remaining := deadline - time.monotonic()) > 0:
        sock.settimeout(remaining)
        data, peer = sock.recvfrom(65536)
        if peer != endpoint or len(data) < QMI_HEADER.size:
            continue
        flags, rx_transaction, rx_message, length = QMI_HEADER.unpack_from(data)
        if (flags, rx_transaction, rx_message) != (2, transaction, message):
            continue
        payload = data[QMI_HEADER.size:]
        if len(payload) != length:
            raise ValueError("incorrect QMI response length")
        fields = decode_tlvs(payload)
        result_tlv = fields.get(2, b"")
        if len(result_tlv) != QMI_RESULT.size:
            raise ValueError("missing or malformed QMI result")
        result, error = QMI_RESULT.unpack(result_tlv)
        if result:
            raise ValueError(f"QMI message {message:#06x} returned error {error}")
        return fields
    raise TimeoutError(f"no response to QMI message {message:#06x}")


def describe(fields, tag, names, encoding="<I"):
    if not fields.get(tag):
        return "not reported"
    value, = struct.unpack(encoding, fields[tag])
    return names[value] if value < len(names) else f"unknown ({value})"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--node", type=int, default=0, help="modem QRTR node (default: 0)")
    parser.add_argument("--binding", type=int, choices=(0, 1, 2), default=0,
                        help="IMSA subscription binding (default: primary)")
    parser.add_argument("--settings", action="store_true", help="also read IMS enable settings")
    args = parser.parse_args()
    if not 0 <= args.node < 2**32 - 1:
        parser.error("--node must be a unicast QRTR node")

    try:
        listing = subprocess.check_output(["qrtr-lookup"], text=True, timeout=12)
        endpoint = qrtr_endpoint(listing, 33, args.node)
        with socket.socket(socket.AF_QIPCRTR, socket.SOCK_DGRAM) as sock:
            request(sock, endpoint, 1, 0x33, struct.pack("<BHI", 0x10, 4, args.binding))
            registration = request(sock, endpoint, 2, 0x20)
            services = request(sock, endpoint, 3, 0x21)
        status = {
            "registration": describe(registration, 0x12, REGISTRATION),
            "registration network": describe(registration, 0x14, NETWORKS),
            "voice service": describe(services, 0x11, SERVICE_STATUS),
            "voice network": describe(services, 0x14, NETWORKS),
            "SMS service": describe(services, 0x10, SERVICE_STATUS),
            "SMS network": describe(services, 0x13, NETWORKS),
        }
        if args.settings:
            endpoint = qrtr_endpoint(listing, 18, args.node)
            with socket.socket(socket.AF_QIPCRTR, socket.SOCK_DGRAM) as sock:
                request(sock, endpoint, 1, 0x98, struct.pack("<BHI", 1, 4, args.binding))
                settings = request(sock, endpoint, 2, 0x90)
            boolean = ("disabled", "enabled")
            status["IMS registration setting"] = describe(settings, 0x18, boolean, "<B")
            status["IMS voice setting"] = describe(settings, 0x11, boolean, "<B")
            status["IMS SMS setting"] = describe(settings, 0x1A, boolean, "<B")
    except (OSError, ValueError, subprocess.SubprocessError, struct.error) as error:
        print(f"IMS query failed: {error}", file=sys.stderr)
        return 1
    for key, value in status.items():
        print(f"{key}: {value}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
