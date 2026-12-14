#!/usr/bin/env python3
"""Authenticated, memory-locked kernel milestone and D-state relay over the Salami USB link."""

import argparse
from collections import deque
import ctypes
import errno
import hmac
import ipaddress
import os
from pathlib import Path
import re
import select
import socket
import time

IDENTITY = Path("/etc/salami-userdata-build")
BOOT_ID = Path("/proc/sys/kernel/random/boot_id")
MAGIC = b"SALAMI-KMSG1"
RECORD = re.compile(
    rb"Linux version |EXT4-fs \(sda14\)|salami-usb|usb0\b|adsp is now up|SPF (?:ready|did not)"
    rb"|TCS wait exceeded|blocked for more than|rpmh.*(?:timeout|waiting)|mdss.*(?:resume|suspend|error)"
    rb"|panel-samsung|msm_dpu|GSI command (?:stalled|IRQ)|received modem (?:stopping|offline|crashed)"
    rb"|Reached target .*?(?:Graphical|Shutdown|Reboot)|reboot: (?:Restarting|Power down)"
    rb"|deferred probe|sync_state\(\)|msm-mdss|disp_cc|dispcc|gpucc|qcom-pcie|qnoc|rpmh|icc_|ufshcd"
    rb"|Salami trial: UFS device WLUN runtime PM pinned|Salami MM boot floor"
    rb"|rmtfs|ipa |wcn7850|ath12k|ramoops|pstore|watchdog|hung|BUG:|Oops:|Call trace:"
    rb"|systemd-shutdown|salami-mdss-hold|salami-prepare-gpu"
)


def lock_process_memory():
    """Best-effort MCL_CURRENT | MCL_FUTURE so UFS stalls do not block paging."""
    try:
        libc = ctypes.CDLL("libc.so.6", use_errno=True)
        # MCL_CURRENT = 1, MCL_FUTURE = 2 on Linux
        libc.mlockall(3)
    except OSError:
        pass


def selected_record(record):
    header, sep, contents = record.partition(b";")
    fields = header.split(b",")
    if not sep or len(fields) < 3 or not all(value.isdigit() for value in fields[:3]):
        return None
    message, _, _ = contents.partition(b"\n")
    if int(fields[0]) % 8 <= 3 or RECORD.search(message):
        return header + b";" + message + b"\n"
    return None


def scan_dstate_tasks():
    """Return set of (pid, tid) currently in uninterruptible sleep ('D')."""
    found = set()
    try:
        with os.scandir("/proc") as proc_it:
            for entry in proc_it:
                if not entry.name.isdigit():
                    continue
                pid = entry.name
                task_dir = f"/proc/{pid}/task"
                try:
                    with os.scandir(task_dir) as task_it:
                        for t_entry in task_it:
                            if not t_entry.name.isdigit():
                                continue
                            tid = t_entry.name
                            try:
                                with open(f"{task_dir}/{tid}/stat", "rb") as sf:
                                    data = sf.read(512)
                                rpar = data.rfind(b")")
                                if rpar > 0 and data[rpar + 2:rpar + 3] == b"D":
                                    found.add((pid, tid))
                            except (OSError, ValueError):
                                continue
                except OSError:
                    continue
    except OSError:
        pass
    return found


def format_dstate_report(persistent_tasks):
    """Build in-memory /proc stack report for tasks stuck in D-state across consecutive scans."""
    if not persistent_tasks:
        return b""
    try:
        uptime = Path("/proc/uptime").read_text(encoding="ascii").split()[0]
    except OSError:
        uptime = "unknown"
    chunks = []
    for pid, tid in sorted(persistent_tasks):
        try:
            comm = Path(f"/proc/{pid}/task/{tid}/comm").read_text(encoding="utf-8", errors="replace").strip()
        except OSError:
            comm = "?"
        try:
            stack = [
                line for line in Path(f"/proc/{pid}/task/{tid}/stack").read_text(encoding="utf-8", errors="replace").splitlines()
                if line.strip()
            ]
        except OSError as exc:
            stack = [f"<stack unavailable: {exc}>"]
        if not stack:
            continue
        chunks.append(f"# D-STATE uptime={uptime} pid={pid} tid={tid} comm={comm}\n".encode("utf-8"))
        for frame in stack[:24]:
            chunks.append(f"#   {frame}\n".encode("utf-8"))
    return b"".join(chunks)


def read_exact(link, length):
    data = bytearray()
    while len(data) < length:
        part = link.recv(length - len(data))
        if not part:
            raise EOFError
        data += part
    return bytes(data)


def read_line(link, limit=128):
    line = bytearray()
    while len(line) < limit:
        line += read_exact(link, 1)
        if line.endswith(b"\n"):
            return bytes(line)
    raise ValueError("Invalid relay greeting")


def server_authenticate(link, key, boot):
    nonce = os.urandom(32)
    link.sendall(MAGIC + nonce)
    if not hmac.compare_digest(read_exact(link, 32), hmac.digest(key, b"client:" + nonce, "sha256")):
        return False
    link.sendall(hmac.digest(key, b"server:" + nonce, "sha256") + boot.encode("ascii") + b"\n")
    return True


def client_authenticate(link, key):
    challenge = read_exact(link, len(MAGIC) + 32)
    if not challenge.startswith(MAGIC):
        raise ValueError("Unexpected relay protocol")
    nonce = challenge[len(MAGIC):]
    link.sendall(hmac.digest(key, b"client:" + nonce, "sha256"))
    if not hmac.compare_digest(read_exact(link, 32), hmac.digest(key, b"server:" + nonce, "sha256")):
        raise ValueError("Relay authentication failed")
    boot = read_line(link).decode("ascii").strip()
    if not re.fullmatch(r"[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}", boot):
        raise ValueError("Invalid boot ID")
    return boot


def follow(kernel, link, deadline):
    pending = deque(maxlen=2400)
    while time.monotonic() < deadline:
        try:
            record = os.read(kernel, 65536)
        except BlockingIOError:
            break
        except OSError as error:
            if error.errno == errno.EPIPE:
                pending.append(b"# kernel records overwritten before replay\n")
                continue
            raise
        if not record:
            break
        if line := selected_record(record):
            pending.append(line)
    for line in pending:
        link.sendall(line)

    prev_d_tasks = set()
    last_d_scan = time.monotonic()
    while (remaining := deadline - time.monotonic()) > 0:
        timeout = 1.0 if remaining == float("inf") else min(1.0, remaining)
        ready, _, _ = select.select([kernel, link], [], [], timeout)
        if link in ready:
            return
        if kernel in ready:
            try:
                record = os.read(kernel, 65536)
            except BlockingIOError:
                record = b""
            except OSError as error:
                if error.errno != errno.EPIPE:
                    raise
                link.sendall(b"# kernel records overwritten while following\n")
                record = b""
            if record:
                if line := selected_record(record):
                    link.sendall(line)
        now_m = time.monotonic()
        if now_m - last_d_scan >= 5.0:
            last_d_scan = now_m
            curr_d_tasks = scan_dstate_tasks()
            persistent = prev_d_tasks & curr_d_tasks
            if persistent:
                report = format_dstate_report(persistent)
                if report:
                    link.sendall(report)
            prev_d_tasks = curr_d_tasks


def serve(args, key):
    identity = IDENTITY.read_text(encoding="utf-8").strip()
    if args.build == "auto":
        if not identity:
            raise ValueError("Missing installed Ubuntu build identity")
    elif identity != args.build:
        raise ValueError("Unexpected installed Ubuntu build")
    lock_process_memory()
    boot = BOOT_ID.read_text(encoding="ascii").strip()
    host = ipaddress.ip_address(args.listen)
    ipv6 = host.version == 6
    deadline = float("inf") if args.seconds == 0 else time.monotonic() + args.seconds
    bind_deadline = time.monotonic() + (180 if args.seconds == 0 else args.seconds)
    with socket.socket(socket.AF_INET6 if ipv6 else socket.AF_INET, socket.SOCK_STREAM) as server:
        server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        if ipv6 and host.is_unspecified:
            server.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 0)
        while time.monotonic() < bind_deadline:
            try:
                scope = socket.if_nametoindex(args.interface)
                server.setsockopt(socket.SOL_SOCKET, socket.SO_BINDTODEVICE, args.interface.encode() + b"\0")
                if ipv6:
                    peer = (str(host), args.port, 0, 0 if host.is_unspecified else scope)
                else:
                    peer = (str(host), args.port)
                server.bind(peer)
                break
            except OSError as error:
                if error.errno not in (None, errno.ENODEV, errno.ENXIO, errno.EADDRNOTAVAIL):
                    raise
                time.sleep(0.5)
        else:
            return
        server.listen(2)
        print(f"Salami kernel relay listening on {args.interface}", flush=True)
        while (remaining := deadline - time.monotonic()) > 0:
            server.settimeout(1.0 if remaining == float("inf") else min(1.0, remaining))
            try:
                link, _ = server.accept()
            except TimeoutError:
                continue
            with link:
                link.settimeout(3)
                try:
                    if not server_authenticate(link, key, boot):
                        continue
                    kernel = os.open("/dev/kmsg", os.O_RDONLY | os.O_NONBLOCK | os.O_CLOEXEC)
                    try:
                        os.lseek(kernel, 0, os.SEEK_SET)
                        follow(kernel, link, deadline)
                    finally:
                        os.close(kernel)
                except (EOFError, BrokenPipeError, ConnectionResetError, TimeoutError):
                    continue


def collect(args, key):
    deadline = float("inf") if args.seconds == 0 else time.monotonic() + args.seconds
    src = (args.source, 0) if args.source else None
    while time.monotonic() < deadline:
        try:
            with socket.create_connection((args.peer, args.port), timeout=95, source_address=src) as link:
                boot = client_authenticate(link, key)
                print(f"Authenticated kernel stream for boot {boot}", flush=True)
                link.settimeout(1)
                with args.output.open("ab", buffering=0) as output:
                    output.write(f"\n# verified boot {boot}\n".encode())
                    while time.monotonic() < deadline:
                        try:
                            part = link.recv(65536)
                        except TimeoutError:
                            continue
                        if not part:
                            break
                        output.write(part)
                if args.once:
                    return
        except (EOFError, OSError):
            pass
        time.sleep(0.5)
    if args.once:
        raise TimeoutError("The authenticated kernel relay did not reply")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="mode", required=True)
    server = commands.add_parser("serve")
    server.add_argument("--build", required=True)
    server.add_argument("--interface", default="usb0")
    server.add_argument("--listen", default="::")
    receiver = commands.add_parser("collect")
    receiver.add_argument("--peer", required=True)
    receiver.add_argument("--source", default="")
    receiver.add_argument("--output", type=Path, required=True)
    receiver.add_argument("--once", action="store_true")
    for command in (server, receiver):
        command.add_argument("--key", type=Path, required=True)
        command.add_argument("--port", type=int, default=17742)
        command.add_argument("--seconds", type=int, default=0)
    args = parser.parse_args()
    key = args.key.read_bytes()
    if len(key) != 32 or not 1 <= args.port <= 65535 or args.seconds < 0:
        parser.error("A 32-byte pairing key, valid port and non-negative deadline are required")
    if args.mode == "serve":
        serve(args, key)
    else:
        collect(args, key)


if __name__ == "__main__":
    main()
