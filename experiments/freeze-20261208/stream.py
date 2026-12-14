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
    r'|Error\(-110\) sending RPMH|Error sending (?:AMC|WAKE|SLEEP) RPMH requests'
    r'|failed to commit|blocked for more than|\btask:.*state:D'
    r'|rpmh_(?:rsc_send_data|write_batch)\+|qcom_icc_bcm_voter_commit\+|gsi_trans_commit_wait\+'
    r'|ipa_(?:modem_stop|table_reset)\+|dpu_.*runtime_(?:suspend|resume)\+|ufshcd_.*\+'
    r'|\b(?:mdss_runtime_(?:suspend|resume)|dpu_kms_enable_commit|icc_set_bw|qcom_icc_set)\+'
    r'|\bSALAMI_(?:PHOC_MDSS_WAIT|MDSS_ICC_WAIT|UFS_ICC_WAIT|UFS_IO_WAIT|DISPLAY_PHASE)\b|salami-trial-reset: (?:armed|eight-minute deadline reached)'
    r'|\bPANEL_(?:DCS_STATE|DPU_IRQ)\b|remote processor modem is now up|stopped remote processor modem|4080000.remoteproc: fatal'
    r'|\bid:\d+ pp:\d+ kickoff timeout\b|\bframe done timeout\b|\bdsi_err_worker: status=[0-9a-fA-F]+'
    r'|\bdata = 0x[0-9a-fA-F]+ and ntohl\(data\) = 0x[0-9a-fA-F]+'
    r'|\bmsm_dsi_host_cmd_rx\b.*(?:Invalid response cmd|ACK_ERR_PACLAGE|Read cmd Tx failed|Set max pkt size failed|rlen=)'
    r'|systemd-shutdown\[1\]|Reached target (?:System Reboot|System Power Off|Shutdown)'
    r'|salami-rpmh-trial-return.service:|rmtfs.service:.*(?:Deactivated|timed out)|SALAMI_FREEZE_OBSERVER_READY'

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
    parser.add_argument('--seconds', type=int, choices=(330, 570), default=330)
    args = parser.parse_args()
    if (not re.fullmatch(r'rpmh-ram-\d{8}T\d{6}Z', args.build)
            or not BOOT_ID.is_file() or BOOT_ID.read_text().strip() != args.build):
        parser.error('the expected temporary RAM trial is required')
    deadline = time.monotonic() + args.seconds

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
                    os.lseek(kernel, 0, os.SEEK_SET)
                    relay(kernel, client, args.build, deadline)
                except (BrokenPipeError, ConnectionResetError, TimeoutError):
                    return
                finally:
                    os.close(kernel)
                return


if __name__ == '__main__':
    main()
