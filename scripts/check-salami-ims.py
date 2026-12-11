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
IMSA_BLOCK_STATUS = struct.Struct("<QIHHIH")
NETWORKS = ("WLAN", "WWAN", "interworking WLAN")
REGISTRATION = ("unregistered", "registering", "registered", "limited")
SERVICE_STATUS = ("unavailable", "limited", "available")
SMS_DOMAINS = ("none", "IMS", "1x", "3GPP")
WMS_REGISTRATION = ("no service", "in progress", "failure", "limited service", "full service")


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


def packets(sock, endpoint, deadline):
    while (remaining := deadline - time.monotonic()) > 0:
        sock.settimeout(remaining)
        try:
            data, peer = sock.recvfrom(65536)
        except TimeoutError:
            return
        if peer != endpoint or len(data) < QMI_HEADER.size:
            continue
        flags, rx_transaction, rx_message, length = QMI_HEADER.unpack_from(data)
        yield flags, rx_transaction, rx_message, length, data[QMI_HEADER.size:]


def request(sock, endpoint, transaction, message, payload=b"", indication=None):
    sock.sendto(QMI_HEADER.pack(0, transaction, message, len(payload)) + payload, endpoint)
    for flags, rx_transaction, rx_message, length, payload in packets(sock, endpoint, time.monotonic() + 5):
        if flags == 4 and indication is not None:
            indication(rx_message, length, payload)
        if (flags, rx_transaction, rx_message) != (2, transaction, message):
            continue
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


def describe_services(fields):
    return {
        "voice service": describe(fields, 0x11, SERVICE_STATUS),
        "voice network": describe(fields, 0x14, NETWORKS),
        "SMS service": describe(fields, 0x10, SERVICE_STATUS),
        "SMS network": describe(fields, 0x13, NETWORKS),
    }


def describe_wms_transport(fields):
    registered = describe(fields, 0x10, ("not registered", "registered"), "<B")
    info = fields.get(0x11)
    if info is None:
        return registered
    transport, capability = struct.unpack("<BB", info)
    transport = "IMS" if transport == 0 else f"unknown transport ({transport})"
    technology = ("3GPP2", "3GPP")
    capability = technology[capability] if capability < len(technology) else f"unknown capability ({capability})"
    return f"{registered}, {transport}, {capability}"


def describe_wms_receive_route(fields):
    routes = fields.get(0x01)
    if routes is None:
        return "not reported"
    if len(routes) < 2 or len(routes) != 2 + 4 * int.from_bytes(routes[:2], "little"):
        raise ValueError("malformed WMS route list")
    actions = ("discard", "store and notify", "transfer to client for ACK", "transfer and ACK")
    ordinary = [action for kind, klass, _, action in struct.iter_unpack("<BBBB", routes[2:])
                if (kind, klass) == (0, 4)]
    if not ordinary:
        return "not reported"
    if len(ordinary) != 1:
        raise ValueError("ambiguous WMS route for SMS without a message class")
    action, = ordinary
    return actions[action] if action < len(actions) else f"unknown action ({action})"


def sms_transport_status(listing, node):
    # These status reads use the modem's primary subscription. They do not bind
    # a WMS client, select a transport, or retrieve any SMS data.
    requests = (
        (3, 0x004D, "NAS LTE SMS domain", lambda fields: describe(fields, 0x38, SMS_DOMAINS)),
        (5, 0x004A, "WMS network registration", lambda fields: describe(fields, 0x10, WMS_REGISTRATION, "<B")),
        (5, 0x0048, "WMS transport", describe_wms_transport),
        (5, 0x0033, "WMS SMS without a message class", describe_wms_receive_route),
    )
    status = {}
    for service, message, label, decode in requests:
        try:
            endpoint = qrtr_endpoint(listing, service, node)
            with socket.socket(socket.AF_QIPCRTR, socket.SOCK_DGRAM) as sock:
                status[label] = decode(request(sock, endpoint, 1, message))
        except (OSError, ValueError, struct.error) as error:
            status[label] = f"unavailable ({error})"
    return status


def watch_imsa(sock, endpoint, seconds):
    started = time.monotonic()
    observed = 0

    def report(message, length, payload):
        nonlocal observed
        if message not in (0x23, 0x24):
            return
        elapsed = time.monotonic() - started
        try:
            if length != len(payload):
                raise ValueError("incorrect indication length")
            fields = decode_tlvs(payload)
            if message == 0x23:
                status = {
                    "registration": describe(fields, 0x11, REGISTRATION),
                    "registration network": describe(fields, 0x13, NETWORKS),
                }
                if 0x10 in fields:
                    status["registration error code"], = struct.unpack("<H", fields[0x10])
            else:
                status = describe_services(fields)
        except (ValueError, struct.error):
            print(f"[{elapsed:.3f}s] ignored malformed IMSA indication {message:#06x}", flush=True)
            return
        observed += 1
        description = ", ".join(f"{key}: {value}" for key, value in status.items())
        print(f"[{elapsed:.3f}s] {description}", flush=True)

    subscriptions = b"".join(QMI_TLV.pack(tag, 1) + b"\x01" for tag in (0x10, 0x11))
    request(sock, endpoint, 6, 0x22, subscriptions, indication=report)
    print(f"Watching IMSA registration and service changes for {seconds} seconds", flush=True)
    for flags, _, message, length, payload in packets(sock, endpoint, time.monotonic() + seconds):
        if flags == 4:
            report(message, length, payload)
    print(f"Observed {observed} IMSA registration or service notifications. Final snapshot follows.", flush=True)


def describe_policy(fields):
    # Read the configured service mask. IMSA reports actual network service.
    value = fields.get(0x19)
    if not value:
        return {"VoLTE policy": "not reported", "SMS policy": "not reported"}
    mask, = struct.unpack("<Q", value)
    return {
        "VoLTE policy": "enabled" if mask & 1 else "disabled",
        "SMS policy": "enabled" if mask & 4 else "disabled",
    }


def describe_volte_restrictions(fields):
    # PHB110 COS15 radio-config items 99 and 100 use bits 5 and 7 of IMSS 0x90 TLV 0x14.
    masks = {"VoLTE home restriction": 0x20, "VoLTE roaming restriction": 0x80}
    value = fields.get(0x14)
    if value is None or len(value) != 8:
        status = "not reported" if value is None else f"invalid ({len(value)} bytes)"
        return dict.fromkeys(masks, status)
    mask, = struct.unpack("<Q", value)
    return {key: "set" if mask & bit else "clear" for key, bit in masks.items()}


def describe_block_status(fields):
    status = {}
    # PHB110 COS15 IMSA 0x0037 uses the same aggregate as block indication 0x0038.
    # The mask selects the applicable reason records. Keep the access tags and codes as reported.
    for tag in (0x10, 0x11, 0x12):
        key = f"IMS registration block {tag:#04x}"
        value = fields.get(tag)
        if value is None:
            status[key] = "not reported"
            continue
        if len(value) != IMSA_BLOCK_STATUS.size:
            raise ValueError(f"malformed {key} field")
        mask, first_type, first_code, second_code, third_type, third_code = IMSA_BLOCK_STATUS.unpack(value)
        details = [f"mask {mask:#x}"]
        if mask & 1:
            details.append(f"bit 0x1 reason type {first_type}, code {first_code}")
        if mask & 2:
            details.append(f"bit 0x2 reason type {first_type}, code {second_code}")
        if mask & 4:
            details.append(f"bit 0x4 reason type {third_type}, code {third_code}")
        status[key] = ", ".join(details)
    return status


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--node", type=int, default=0, help="modem QRTR node (default: 0)")
    parser.add_argument("--binding", type=int, choices=(0, 1, 2), default=0,
                        help="IMSA subscription binding (default: primary)")
    parser.add_argument("--settings", action="store_true", help="also read IMS enable settings")
    parser.add_argument("--policy", action="store_true", help="also read the IMS policy service mask")
    parser.add_argument("--pdp", action="store_true", help="also read whether the modem established an IMS data session")
    parser.add_argument("--block", action="store_true", help="also read IMS registration block status")
    parser.add_argument("--sms-transport", action="store_true",
                        help="also read the primary NAS SMS domain and WMS network registration")
    parser.add_argument("--watch", type=int, metavar="SECONDS",
                        help="watch registration and service notifications before the final snapshot")
    args = parser.parse_args()
    if not 0 <= args.node < 2**32 - 1:
        parser.error("--node must be a unicast QRTR node")
    if args.watch is not None and args.watch < 1:
        parser.error("--watch must specify a positive number of seconds")
    if args.sms_transport and args.binding != 0:
        parser.error("--sms-transport reports the primary subscription only")

    block_status = {}
    block_error = None
    try:
        listing = subprocess.check_output(["qrtr-lookup"], text=True, timeout=12)
        endpoint = qrtr_endpoint(listing, 33, args.node)
        with socket.socket(socket.AF_QIPCRTR, socket.SOCK_DGRAM) as sock:
            request(sock, endpoint, 1, 0x33, struct.pack("<BHI", 0x10, 4, args.binding))
            if args.watch is not None:
                watch_imsa(sock, endpoint, args.watch)
            registration = request(sock, endpoint, 2, 0x20)
            services = request(sock, endpoint, 3, 0x21)
            if args.pdp:
                pdp = request(sock, endpoint, 4, 0x28)
            if args.block:
                try:
                    block_status = describe_block_status(request(sock, endpoint, 5, 0x37))
                except (OSError, ValueError) as error:
                    block_error = str(error)
        status = {
            "registration": describe(registration, 0x12, REGISTRATION),
            "registration network": describe(registration, 0x14, NETWORKS),
            **describe_services(services),
        }
        if registration.get(0x11):
            error, = struct.unpack("<H", registration[0x11])
            status["registration error code"] = error
        if args.pdp:
            status["IMS data session"] = describe(pdp, 0x10, ("inactive", "active"), "<B")
        status.update(block_status)
        if args.sms_transport:
            status.update(sms_transport_status(listing, args.node))
        if args.settings or args.policy:
            endpoint = qrtr_endpoint(listing, 18, args.node)
            with socket.socket(socket.AF_QIPCRTR, socket.SOCK_DGRAM) as sock:
                request(sock, endpoint, 1, 0x98, struct.pack("<BHI", 1, 4, args.binding))
                if args.settings:
                    settings = request(sock, endpoint, 2, 0x90)
                    boolean = ("disabled", "enabled")
                    # IMSS Get Services Enabled uses different TLVs from the set request.
                    status["IMS service setting"] = describe(settings, 0x19, boolean, "<B")
                    status["IMS voice setting"] = describe(settings, 0x11, boolean, "<B")
                    status["IMS SMS setting"] = describe(settings, 0x1B, boolean, "<B")
                    # The stock QCRIL radio-config Mobile Data setting is separate from the VoLTE switch.
                    status["IMS mobile data setting"] = describe(settings, 0x13, boolean, "<B")
                    status.update(describe_volte_restrictions(settings))
                if args.policy:
                    status.update(describe_policy(request(sock, endpoint, 3, 0x48)))
    except (OSError, ValueError, subprocess.SubprocessError, struct.error) as error:
        print(f"IMS query failed: {error}", file=sys.stderr)
        return 1
    for key, value in status.items():
        print(f"{key}: {value}")
    if block_error is not None:
        print(f"IMS registration block query failed: {block_error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
