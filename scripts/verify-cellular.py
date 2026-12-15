#!/usr/bin/env python3
"""Verify an existing Salami cellular bearer with an interface-bound HTTPS request."""

import argparse
import ipaddress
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
    info = json.loads(command('ip', '-j', 'address', 'show', 'dev', interface))
    addresses = {ipaddress.ip_address(item['local']) for device in info for item in device['addr_info']
                 if item['scope'] == 'global' and not item.get('tentative') and not item.get('dadfailed')}
    if not addresses:
        raise RuntimeError('No usable IPv4 or IPv6 address assigned to the cellular interface')
    context = ssl.create_default_context()
    stats = Path('/sys/class/net', interface, 'statistics')
    for version, family in ((4, socket.AF_INET), (6, socket.AF_INET6)):
        sources = {addr for addr in addresses if addr.version == version}
        if sources and probe_family(interface, context, stats, sources, version, family):
            return
    raise RuntimeError('All interface-bound HTTPS requests failed')


def probe_family(interface, context, stats, sources, version, family):
    for host, path in TARGETS:
        try:
            records = socket.getaddrinfo(host, 443, family, socket.SOCK_STREAM)
            if not records:
                continue
            address = records[0][4]
            route = json.loads(command('ip', '-j', f'-{version}', 'route', 'get', address[0], 'oif', interface))
            if not route or route[0].get('dev') != interface:
                raise RuntimeError('No matching cellular route')
            rx_before = int((stats / 'rx_bytes').read_text())
            tx_before = int((stats / 'tx_bytes').read_text())
            with socket.socket(family, socket.SOCK_STREAM) as stream:
                stream.settimeout(5)
                stream.setsockopt(socket.SOL_SOCKET, socket.SO_BINDTODEVICE, interface.encode() + b'\0')
                stream.connect(address)
                if ipaddress.ip_address(stream.getsockname()[0]) not in sources:
                    raise RuntimeError('HTTPS socket has a non-cellular source address')
                with context.wrap_socket(stream, server_hostname=host) as tls:
                    tls.sendall(f'GET {path} HTTP/1.1\r\nHost: {host}\r\nConnection: close\r\n\r\n'.encode('ascii'))
                    with tls.makefile('rb') as response:
                        status = re.match(rb'^HTTP/1\.[01] (200|204)\b', response.readline(256))
                    if not status:
                        raise RuntimeError('HTTPS response was neither 200 nor 204')
            if int((stats / 'rx_bytes').read_text()) <= rx_before or int((stats / 'tx_bytes').read_text()) <= tx_before:
                raise RuntimeError('Cellular RX and TX counters did not both advance')
            print(f'HTTPS {status[1].decode()} over {interface} IPv{version}, with RX and TX counters increased.', flush=True)
            return True
        except (OSError, RuntimeError, subprocess.TimeoutExpired) as failure:
            print(f'{host} IPv{version}: {type(failure).__name__}', file=sys.stderr)
    return False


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
