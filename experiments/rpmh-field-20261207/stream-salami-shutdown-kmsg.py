#!/usr/bin/env python3
"""Carry selected kernel messages over the temporary trial's USB link."""

import argparse
import errno
from ipaddress import IPv4Address
import os
from pathlib import Path
import re
import select
import socket
import time


BOOT_ID = Path('/run/salami-userdata-trial/boot-id')
RECORD = re.compile(
    r'\bGSI command (?:stalled|IRQ):|\bipa .*received modem (?:stopping|offline|crashed) event'
    r'|rmtfs\.service: State .*timed out|\btask rmtfs:\d+ blocked for more than'
    r'|\brpmh .*: (?:TCS(?: wait exceeded|=)|waiting cmd=)|\breboot: (?:Restarting|Power down)'
)


def format_record(record):
    header, separator, content = record.partition(b';')
    fields = header.split(b',')
    if not separator or len(fields) < 3 or not fields[2].isdigit():
        return None
    message = content.split(b'\n', 1)[0].decode('utf-8', 'replace')
    if RECORD.search(message):
        stamp = int(fields[2]) / 1_000_000
        return f'[{stamp:.6f}] {message}\n'.encode('utf-8')
    return None


def relay(kernel, client, build, deadline):
    client.settimeout(2)
    client.sendall(f'Salami shutdown log {build}\n'.encode('ascii'))
    while (remaining := deadline - time.monotonic()) > 0:
        readable, _, _ = select.select([kernel, client], [], [], min(remaining, 2))
        if client in readable:
            # The receiver does not send commands or data.
            return
        if kernel not in readable:
            continue
        try:
            record = os.read(kernel, 65536)
        except BlockingIOError:
            continue
        except OSError as error:
            if error.errno != errno.EPIPE:
                raise
            client.sendall(b'Kernel message records lost before read\n')
            continue
        if line := format_record(record):
            client.sendall(line)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--build', required=True)
    parser.add_argument('--interface', default='usb0')
    parser.add_argument('--listen', type=IPv4Address, default=IPv4Address('192.168.77.2'))
    parser.add_argument('--peer', type=IPv4Address, default=IPv4Address('192.168.77.10'))
    parser.add_argument('--port', type=int, default=17742)
    args = parser.parse_args()
    if (not re.fullmatch(r'rpmh-ram-\d{8}T\d{6}Z', args.build)
            or not BOOT_ID.is_file() or BOOT_ID.read_text().strip() != args.build):
        parser.error('the expected temporary RAM trial is required')
    deadline = time.monotonic() + 330

    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as server:
        server.setsockopt(socket.SOL_SOCKET, socket.SO_BINDTODEVICE, args.interface.encode() + b'\0')
        server.bind((str(args.listen), args.port))
        server.listen(1)
        while (remaining := deadline - time.monotonic()) > 0:
            server.settimeout(remaining)
            try:
                client, (address, _) = server.accept()
            except TimeoutError:
                return
            with client:
                if address != str(args.peer):
                    continue
                kernel = os.open('/dev/kmsg', os.O_RDONLY | os.O_NONBLOCK | os.O_CLOEXEC)
                try:
                    os.lseek(kernel, 0, os.SEEK_END)
                    relay(kernel, client, args.build, deadline)
                except (BrokenPipeError, ConnectionResetError, TimeoutError):
                    return
                finally:
                    os.close(kernel)
                return


if __name__ == '__main__':
    main()
