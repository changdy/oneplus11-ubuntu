set -eu
umask 077
exec 9>/run/salami-sms-ims-inbound.lock
flock -n 9
[ "$(tr -d '\000' </proc/device-tree/model)" = 'OnePlus 11 (salami)' ]
[ "$(cat /etc/salami-userdata-build)" = 'phb110-ubuntu-userdata-20261205T050700Z' ]
marker=/var/lib/rmtfs/.salami-mobile-ready
[ -f "$marker" ] && [ ! -L "$marker" ] && [ "$(cat "$marker")" = "$(cat /etc/salami-userdata-build)" ]
systemctl is-active --quiet rmtfs ModemManager
[ "$(systemctl show -p ActiveState --value 81voltd)" = inactive ]
[ -z "$(qrtr-lookup | awk '$1==770 {print $1}')" ]
base=$(cat /proc/sys/kernel/random/boot_id)
mm_pid=$(systemctl show -p MainPID --value ModemManager)
ip -4 -o addr show dev qmapmux0.0 scope global | grep -q .
active_ims() {
    python3 - <<'PY'
import json, subprocess
def mm(*args):
    return json.loads(subprocess.check_output(("mmcli", *args, "-J"), timeout=7))
modem, = mm("-L")["modem-list"]
for path in mm("-m", modem)["modem"]["generic"].get("bearers", []):
    report = mm("-b", path)["bearer"]
    apn = report["properties"].get("apn") or ""
    status = report["status"]
    if apn.casefold() == "ims" and status["connected"] in ("yes", True):
        if status.get("interface") == "qmapmux0.0":
            raise SystemExit("IMS has the Internet interface")
        print(path)
PY
}
start=$(date +%s)
[ -z "$(active_ims)" ] || {
    echo 'Existing IMS bearer must be released before this test'
    exit 5
}
ip -4 -o addr show dev qmapmux0.0 scope global | grep -q .
cleanup() {
    trap - EXIT HUP INT TERM
    systemctl stop 81voltd.service
    if [ "$(cat /proc/sys/kernel/random/boot_id)" = "$base" ] &&
        [ "$(systemctl show -p MainPID --value ModemManager)" = "$mm_pid" ]; then
        for bearer in $(active_ims); do
            echo 'Disconnecting an IMS bearer created in this test window'
            mmcli -b "$bearer" --disconnect --timeout=15 || :
        done
    fi
    systemctl stop salami-sms-wms-rollback.timer || :
    printf '81voltd restored='
    systemctl show -p ActiveState --value 81voltd
    printf 'modem manager PID unchanged='
    [ "$(systemctl show -p MainPID --value ModemManager)" = "$mm_pid" ] && echo yes || echo no
    printf 'boot unchanged='
    [ "$(cat /proc/sys/kernel/random/boot_id)" = "$base" ] && echo yes || echo no
    mmcli -m any -K | grep -E '^modem\.(generic\.state +:|3gpp\.registration-state)'
    python3 - --apn ctnet <<'CELLULARCHECK' || :
#!/usr/bin/env python3
"""Verify an existing Salami cellular bearer with an interface-bound HTTPS request."""

import argparse
import json
import os
from pathlib import Path
import re
import socket
import ssl
import subprocess
import sys
import time


TARGETS = (
    ('connectivitycheck.platform.hicloud.com', '/generate_204'),
    ('connect.rom.miui.com', '/generate_204'),
    ('www.baidu.com', '/robots.txt'),
)


def command(*args):
    result = subprocess.run(args, capture_output=True, text=True, timeout=8,
                            env=dict(os.environ, LC_ALL='C'))
    if result.returncode:
        raise RuntimeError(f'{args[0]} {args[-1]} exited with status {result.returncode}')
    return result.stdout


def bearer_state(apn=None):
    modems = json.loads(command('mmcli', '-L', '-J'))['modem-list']
    if len(modems) != 1:
        raise RuntimeError('Expected exactly one ModemManager modem')
    modem = json.loads(command('mmcli', '-m', modems[0], '-J'))['modem']
    generic = modem['generic']
    active = []
    for path in generic.get('bearers', []):
        bearer = json.loads(command('mmcli', '-b', path, '-J'))['bearer']
        if apn is not None and (bearer.get('properties', {}).get('apn') or '').casefold() != apn.casefold():
            continue
        status = bearer['status']
        interface = status.get('interface') or ''
        if status.get('connected') in ('yes', True) and re.fullmatch(r'(?:qmapmux|rmnet)[\w.-]+', interface):
            active.append((path, interface))
    if len(active) != 1:
        if apn is not None:
            raise RuntimeError(f'Expected one connected QMAP or rmnet bearer for APN {apn}')
        raise RuntimeError('Expected one connected QMAP or rmnet data bearer')
    return active[0], modem['3gpp']['registration-state'], tuple(generic['access-technologies'])


def radio_state(apn=None):
    bearer, registration, technologies = bearer_state(apn)
    dsd = command('qmicli', '-d', 'qrtr://0', '--dsd-get-system-status')
    preferred = re.search(r"(?m)^System \[0\].*:\n[ \t]*Network type: '3gpp'\n"
                          r"[ \t]*RAT: '([^']+)'\n[ \t]*Service option: '([^']+)'", dsd)
    rf = command('qmicli', '-d', 'qrtr://0', '--nas-get-rf-band-info')
    active_nr = bool(re.search(r"(?im)^\s*Active Band Class:\s*'(?:nr5g|ngran|5gnr)[^']*'", rf))
    rat_name = preferred[1] if preferred else 'unknown'
    dsd_nr = rat_name == '3gpp-5g' or bool(
        preferred and re.search(r'\b3gpp-so-mask-5g-(?:nsa|sa)\b', preferred[2]))
    nr = registration == 'home' and '5gnr' in technologies and dsd_nr and active_nr
    print(f'Network {registration}, MM {", ".join(technologies)}, DSD {rat_name}, '
          f'active NR band {active_nr}', flush=True)
    return bearer, nr


def verify_https(interface):
    info = json.loads(command('ip', '-j', '-4', 'address', 'show', 'dev', interface))
    addresses = {item['local'] for device in info for item in device['addr_info'] if item['scope'] == 'global'}
    if not addresses:
        raise RuntimeError('No IPv4 address assigned to the cellular interface')
    context = ssl.create_default_context()
    stats = Path('/sys/class/net', interface, 'statistics')
    for host, path in TARGETS:
        try:
            address = socket.getaddrinfo(host, 443, socket.AF_INET, socket.SOCK_STREAM)[0][4]
            route = json.loads(command('ip', '-j', '-4', 'route', 'get', address[0], 'oif', interface))
            if not route or route[0].get('dev') != interface:
                raise RuntimeError('No matching cellular route')
            rx_before = int((stats / 'rx_bytes').read_text())
            tx_before = int((stats / 'tx_bytes').read_text())
            with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as stream:
                stream.settimeout(5)
                stream.setsockopt(socket.SOL_SOCKET, socket.SO_BINDTODEVICE, interface.encode() + b'\0')
                stream.connect(address)
                if stream.getsockname()[0] not in addresses:
                    raise RuntimeError('HTTPS socket has a non-cellular source address')
                with context.wrap_socket(stream, server_hostname=host) as tls:
                    tls.sendall(f'GET {path} HTTP/1.1\r\nHost: {host}\r\nConnection: close\r\n\r\n'.encode('ascii'))
                    with tls.makefile('rb') as response:
                        status = re.match(rb'^HTTP/1\.[01] (200|204)\b', response.readline(256))
                    if not status:
                        raise RuntimeError('HTTPS response was neither 200 nor 204')
            if int((stats / 'rx_bytes').read_text()) <= rx_before or int((stats / 'tx_bytes').read_text()) <= tx_before:
                raise RuntimeError('Cellular RX and TX counters did not both advance')
            print(f'HTTPS {status[1].decode()} over {interface}, with RX and TX counters increased.', flush=True)
            return
        except (OSError, RuntimeError, subprocess.TimeoutExpired) as failure:
            print(f'{host}: {type(failure).__name__}', file=sys.stderr)
    raise RuntimeError('All interface-bound HTTPS requests failed')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--require-nr', action='store_true', help='require verified NR before and after HTTPS')
    parser.add_argument('--apn', help='select the Internet bearer by APN when IMS is also connected')
    parser.add_argument('--wait', type=int, default=60, help='seconds to look for NR (default: 60)')
    args = parser.parse_args()
    if args.wait < 1:
        parser.error('--wait must be positive')

    deadline = time.monotonic() + args.wait
    while True:
        try:
            bearer, nr = radio_state(args.apn)
        except (RuntimeError, subprocess.TimeoutExpired):
            if not args.require_nr or time.monotonic() >= deadline:
                raise
            time.sleep(2)
            continue
        if nr or not args.require_nr or time.monotonic() >= deadline:
            verify_https(bearer[1])
            after, still_nr = radio_state(args.apn)
            if after != bearer:
                raise RuntimeError('Cellular bearer changed during the HTTPS check')
            if nr and still_nr:
                print('NR data service and an active NR band were present before and after HTTPS.')
                return 0
            if not args.require_nr:
                return 0
            if time.monotonic() >= deadline:
                print('Cellular HTTPS passed, but NR was not verified.', file=sys.stderr)
                return 2
        time.sleep(2)


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (OSError, RuntimeError, ValueError, KeyError, subprocess.TimeoutExpired) as failure:
        sys.exit(f'Cellular check failed: {failure}')
CELLULARCHECK
}
systemd-run --quiet --unit=salami-sms-wms-rollback --on-active=395s /usr/bin/systemctl stop 81voltd.service
trap cleanup EXIT
trap 'exit 2' HUP INT TERM
systemctl start 81voltd.service
systemctl is-active --quiet 81voltd.service
ready=
last=
deadline=$((start + 210))
while [ "$(date +%s)" -lt "$deadline" ]; do
    result=$(python3 - --pdp --block --sms-transport <<'IMSCHECK'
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


def sms_transport_status(listing, node):
    # These status reads use the modem's primary subscription. They do not bind
    # a WMS client, select a transport, or retrieve any SMS data.
    requests = (
        (3, 0x004D, 0x38, SMS_DOMAINS, "<I", "NAS LTE SMS domain"),
        (5, 0x004A, 0x10, WMS_REGISTRATION, "<B", "WMS network registration"),
    )
    status = {}
    for service, message, tag, names, encoding, label in requests:
        try:
            endpoint = qrtr_endpoint(listing, service, node)
            with socket.socket(socket.AF_QIPCRTR, socket.SOCK_DGRAM) as sock:
                status[label] = describe(request(sock, endpoint, 1, message), tag, names, encoding)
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
IMSCHECK
    ) || :
    if [ "$result" != "$last" ]; then
        printf '%s\n' "$result"
        last=$result
    fi
    if printf '%s\n' "$result" | grep -Fxq 'registration: registered' &&
        printf '%s\n' "$result" | grep -Fxq 'SMS service: available' &&
        printf '%s\n' "$result" | grep -Fxq 'NAS LTE SMS domain: IMS' &&
        printf '%s\n' "$result" | grep -Fxq 'WMS network registration: full service'; then
        ready=yes
        break
    fi
    sleep 3
done
[ "$ready" = yes ] || { echo 'No IMS SMS service in the three-minute observation window'; exit 3; }
if [ "$(cat /proc/sys/kernel/random/boot_id)" != "$base" ]; then exit 4; fi
python3 - <<'SMSCHECK'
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




def radio_identity():
    modem, = json.loads(subprocess.check_output(("mmcli", "-L", "-J"), timeout=7))["modem-list"]
    info = json.loads(subprocess.check_output(("mmcli", "-m", modem, "-J"), timeout=7))["modem"]
    if info["3gpp"].get("operator-code") != "46011" or info["3gpp"].get("registration-state") != "home":
        raise RuntimeError("Expected the home China Telecom SIM")
    manager = subprocess.check_output(("systemctl", "show", "ModemManager", "-p", "MainPID", "--value"), text=True, timeout=7).strip()
    listing = subprocess.check_output(("qrtr-lookup",), text=True, timeout=7)
    return modem, manager, qrtr_endpoint(listing, 5, 0)
def raw_send(sock, initial, transaction, label, payload):
    endpoint = initial[2]
    if initial != radio_identity():
        raise RuntimeError("Modem identity changed before submitting the inquiry")
    message_id = 0x0020
    print(datetime.now(timezone.utc).isoformat(timespec="seconds"), label,
          "submitting 101 to official short code 10001", flush=True)
    sock.sendto(QMI_HEADER.pack(0, transaction, message_id, len(payload)) + payload, endpoint)
    deadline = time.monotonic() + 120
    while (remaining := deadline - time.monotonic()) > 0:
        sock.settimeout(min(remaining, 5))
        try:
            wire, peer = sock.recvfrom(65536)
        except TimeoutError:
            if initial != radio_identity():
                raise RuntimeError("Modem identity changed while waiting for the inquiry result")
            continue
        if peer != endpoint or len(wire) < QMI_HEADER.size:
            continue
        flags, txn, message, length = QMI_HEADER.unpack_from(wire)
        if (flags, txn, message) != (2, transaction, message_id):
            continue
        body = wire[QMI_HEADER.size:]
        if len(body) != length:
            raise ValueError("Incorrect WMS response length")
        result = decode_tlvs(body)
        response = result.get(0x02, b"")
        if len(response) != QMI_RESULT.size:
            raise ValueError("Missing or invalid WMS result TLV")
        status, error = QMI_RESULT.unpack(response)
        optional = {"raw_message_id": (0x01, 2), "delivery_failure_type": (0x13, 1)}
        details = {name: int.from_bytes(result[tag], "little") for name, (tag, size) in optional.items()
                   if len(result.get(tag, b"")) == size}
        cause = result.get(0x12, b"")
        if len(cause) == 3:
            details.update(rp_cause=int.from_bytes(cause[:2], "little"), tp_cause=cause[2])
        print(datetime.now(timezone.utc).isoformat(timespec="seconds"), label,
              f"QMI result={status} error={error}", details, flush=True)
        if initial != radio_identity():
            raise RuntimeError("Modem identity changed before the result could be verified")
        return status, error, details
    raise TimeoutError("WMS result unknown at the observation deadline")



#!/usr/bin/env python3
"""Watch new ModemManager SMS objects without recording addresses or content."""

import argparse
from datetime import datetime, timezone
import json
import subprocess

from gi.repository import Gio, GLib


MODEM_MANAGER = "org.freedesktop.ModemManager1"
MESSAGING = f"{MODEM_MANAGER}.Modem.Messaging"
SMS = f"{MODEM_MANAGER}.Sms"
PROPERTIES = "org.freedesktop.DBus.Properties"
BUS_NAME = "org.freedesktop.DBus"
BUS_PATH = "/org/freedesktop/DBus"
STATES = ("unknown", "stored", "receiving", "received", "sending", "sent")
SAFE_PROPERTIES = ("State", "PduType", "DeliveryState")


def log(message):
    timestamp = datetime.now(timezone.utc).isoformat(timespec="seconds")
    print(f"{timestamp} {message}", flush=True)


class SmsMonitor:
    def __init__(self, bus):
        self.bus = bus
        self.messages = {}
        self.sequence = 0

    def get_property(self, path, name):
        try:
            reply = self.bus.call_sync(
                MODEM_MANAGER, path, PROPERTIES, "Get",
                GLib.Variant("(ss)", (SMS, name)), GLib.VariantType.new("(v)"),
                Gio.DBusCallFlags.NONE, 800, None,
            )
        except GLib.Error:
            return None
        return reply.get_child_value(0).get_variant().get_uint32()

    def report(self, path, fields):
        sequence, observed = self.messages[path]
        changes = {name: value for name, value in fields.items()
                   if value is not None and observed.get(name) != value}
        if not changes:
            return
        observed.update(changes)
        state = changes.get("State")
        if state is not None and state < len(STATES):
            changes["State"] = STATES[state]
        log(f"sms {sequence} " + " ".join(f"{name}={value}" for name, value in changes.items()))

    def message_signal(self, _bus, _sender, _modem, _iface, signal, parameters, _data=None):
        if signal == "Deleted":
            path = parameters.get_child_value(0).get_string()
            existing = self.messages.pop(path, None)
            if existing is not None:
                log(f"sms {existing[0]} removed")
            return

        path, received = parameters.unpack()
        if path in self.messages:
            return
        self.sequence += 1
        self.messages[path] = (self.sequence, {})
        direction = "network inbound" if received else "locally created"
        log(f"sms {self.sequence} {direction}")
        self.report(path, {name: self.get_property(path, name) for name in SAFE_PROPERTIES})

    def properties_changed(self, _bus, _sender, path, _iface, _signal, parameters, _data=None):
        if path not in self.messages:
            return
        updates = parameters.get_child_value(1)
        changed = {}
        for name in SAFE_PROPERTIES:
            value = updates.lookup_value(name, GLib.VariantType.new("u"))
            if value is not None:
                changed[name] = value.get_uint32()
        self.report(path, changed)


def observe_messages(timeout, on_ready=None):
    bus = Gio.bus_get_sync(Gio.BusType.SYSTEM, None)

    def current_owner():
        owner = bus.call_sync(
            BUS_NAME, BUS_PATH, BUS_NAME, "GetNameOwner",
            GLib.Variant("(s)", (MODEM_MANAGER,)), GLib.VariantType.new("(s)"),
            Gio.DBusCallFlags.NONE, 3000, None,
        )
        return owner.unpack()[0]

    original_owner = current_owner()
    response = subprocess.check_output(("mmcli", "-L", "-J"), text=True, timeout=8)
    modem, = json.loads(response)["modem-list"]
    monitor = SmsMonitor(bus)
    flags = Gio.DBusSignalFlags.NONE
    loop = GLib.MainLoop()
    invalidated = False

    def invalidate(message):
        nonlocal invalidated
        invalidated = True
        log(message)
        loop.quit()

    def watch_owner(_bus, _sender, _path, _iface, _signal, parameters, _data=None):
        _, old, new = parameters.unpack()
        if old == original_owner and new != original_owner:
            invalidate("ModemManager restarted or exited; this test window is inconclusive")

    def watch_modem(_bus, _sender, _path, _iface, _signal, parameters, _data=None):
        path, interfaces = parameters.unpack()
        if path == modem and any(interface in {MESSAGING, MODEM_MANAGER + ".Modem"} for interface in interfaces):
            invalidate("Modem disappeared from ModemManager; this test window is inconclusive")

    observers = [
        bus.signal_subscribe(MODEM_MANAGER, MESSAGING, name, modem, None,
                             flags, monitor.message_signal)
        for name in ("Added", "Deleted")
    ]
    observers.append(bus.signal_subscribe(
        MODEM_MANAGER, PROPERTIES, "PropertiesChanged", None, SMS, flags,
        monitor.properties_changed,
    ))
    observers.append(bus.signal_subscribe(
        BUS_NAME, BUS_NAME, "NameOwnerChanged", BUS_PATH, MODEM_MANAGER, flags, watch_owner,
    ))
    observers.append(bus.signal_subscribe(
        MODEM_MANAGER, "org.freedesktop.DBus.ObjectManager", "InterfacesRemoved",
        "/org/freedesktop/ModemManager1", None, flags, watch_modem,
    ))

    def stop():
        loop.quit()
        return GLib.SOURCE_REMOVE

    timeout_source = GLib.timeout_add_seconds(timeout, stop)
    bus.flush_sync(None)
    try:
        if current_owner() != original_owner:
            raise SystemExit("ModemManager changed before the observation started")
        log("watching new SMS objects")
        if on_ready is not None:
            on_ready()
        loop.run()
    finally:
        if GLib.MainContext.default().find_source_by_id(timeout_source) is not None:
            GLib.source_remove(timeout_source)
        for observer in observers:
            bus.signal_unsubscribe(observer)
        log(f"watch stopped after observing {monitor.sequence} new SMS object(s)")
    if invalidated:
        raise SystemExit(2)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--timeout", type=int, default=180, help="seconds to observe new objects")
    args = parser.parse_args()
    if args.timeout < 1:
        parser.error("--timeout must be positive")
    observe_messages(args.timeout)



def test_carrier_query():
    from threading import Thread
    from queue import Queue
    bus = Gio.bus_get_sync(Gio.BusType.SYSTEM, None)
    modem, = json.loads(subprocess.check_output(("mmcli", "-L", "-J"), timeout=8))["modem-list"]
    modem_info = json.loads(subprocess.check_output(("mmcli", "-m", modem, "-J"), timeout=8))["modem"]
    cellular = modem_info["3gpp"]
    generic = modem_info["generic"]
    if cellular["operator-code"] != "46011" or cellular["registration-state"] != "home" or generic["state"] not in ("registered", "connected"):
        raise SystemExit("Expected a single home-registered China Telecom modem")
    log(f"China Telecom registration={cellular['registration-state']} modem={generic['state']}")

    def method(path, interface, name, args=None, sig="()", timeout=8000):
        return bus.call_sync(MODEM_MANAGER, path, interface, name, args,
                             GLib.VariantType.new(sig), Gio.DBusCallFlags.NONE,
                             timeout, None).unpack()

    results = Queue()

    def send():
        try:
            identity = radio_identity()
            # Compare the same official query with the default Android TP-VPF unset.
            # Add the one-byte SMS On IMS option using libqmi's WMS Raw Send TLV 0x13.
            payload = bytes.fromhex("011100060e0000010005810100f100000331580c13010001")
            with socket.socket(socket.AF_QIPCRTR, socket.SOCK_DGRAM) as sock:
                status, error, _ = raw_send(sock, identity, 201, "Explicit IMS without TP validity", payload)
            results.put(status == 0 and error == 0)
        except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as error:
            log(f"WMS submission failed: {type(error).__name__}")
            results.put(False)

    candidates = set()
    replies = []
    def on_added(_bus, _sender, _path, _iface, _signal, values, _data=None):
        path, inbound = values.unpack()
        if inbound:
            candidates.add(path)

    def inspect():
        for path in tuple(candidates):
            try:
                number, = method(path, PROPERTIES, "Get", GLib.Variant("(ss)", (SMS, "Number")), "(v)")
                state, = method(path, PROPERTIES, "Get", GLib.Variant("(ss)", (SMS, "State")), "(v)")
                pdu, = method(path, PROPERTIES, "Get", GLib.Variant("(ss)", (SMS, "PduType")), "(v)")
            except GLib.Error:
                continue
            if number in ("10001", "+8610001", "8610001") and state == 3 and pdu == 1:
                replies.append(path)
                log("China Telecom 10001 inbound SMS-DELIVER received")
                return GLib.SOURCE_REMOVE
        return GLib.SOURCE_CONTINUE

    observer = bus.signal_subscribe(MODEM_MANAGER, MESSAGING, "Added", modem, None,
                                   Gio.DBusSignalFlags.NONE, on_added)
    thread = Thread(target=send, daemon=True)
    poll = GLib.timeout_add(750, inspect)
    try:
        observe_messages(128, on_ready=thread.start)
    finally:
        if GLib.MainContext.default().find_source_by_id(poll) is not None:
            GLib.source_remove(poll)
        bus.signal_unsubscribe(observer)
        if thread.ident is not None:
            thread.join(1)
    accepted = False if results.empty() else results.get()
    log(f"verdict submitted={accepted} reply={bool(replies)}")
    return 0 if accepted and replies else 1

raise SystemExit(test_carrier_query())
SMSCHECK
