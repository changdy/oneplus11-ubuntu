#!/usr/bin/env python3
"""Check USB NCM transfers with a known PHB110 boot and pinned SSH host key."""
import argparse
from hashlib import sha256
from ipaddress import IPv4Address
import os
from pathlib import Path
import subprocess
import time
from uuid import UUID


STATE = ("cat /proc/sys/kernel/random/boot_id /sys/class/udc/*/state "
         "/sys/class/udc/*/current_speed /sys/class/net/usb0/carrier_changes")


def command(mode, size):
    # Each reply includes the same four lines before and after the binary payload.
    body = "cat" if mode == "echo" else (
        "sha256sum && python3 -B -c 'import hashlib,os,sys; "
        f"data=os.urandom({size}); "
        "sys.stdout.buffer.write(hashlib.sha256(data).digest()+data)'"
    )
    return f"{STATE} && {body} && {STATE}"


def verify(reply, sent, boot, speed, mode, previous):
    identity, state, rate, changes, body = reply.split(b"\n", 4)
    if (identity, state, rate) != (boot, b"configured", speed):
        raise ValueError("unexpected boot, USB state or negotiated speed")
    if not changes.isdigit() or (previous is not None and previous != changes):
        raise ValueError("carrier changed between transfers")
    trailer = b"\n".join((identity, state, rate, changes, b""))
    if not body.endswith(trailer):
        raise ValueError("USB status changed during transfer or reply truncated")
    payload = body[:-len(trailer)]
    if mode == "echo":
        if payload != sent:
            raise ValueError("echo mismatch")
    else:
        upload, data = payload.split(b"\n", 1)
        if upload.split() != [sha256(sent).hexdigest().encode(), b"-"]:
            raise ValueError("upload digest mismatch")
        if len(data) != 32 + len(sent) or data[:32] != sha256(data[32:]).digest():
            raise ValueError("download size or digest mismatch")
    return changes


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--boot-id-file", type=Path, required=True,
                        help="boot_id of the independently verified running system")
    parser.add_argument("--known-hosts", type=Path, required=True)
    parser.add_argument("--bind", type=IPv4Address, required=True, help="local USB NCM IPv4 address")
    parser.add_argument("--mode", choices=("echo", "hash"), required=True)
    parser.add_argument("--speed", choices=("high-speed", "full-speed"), default="high-speed")
    parser.add_argument("--rounds", type=int, default=1)
    parser.add_argument("--mib", type=int, default=2)
    parser.add_argument("--delay", type=float, default=1.5)
    args = parser.parse_args()
    if not (1 <= args.rounds <= 1000 and 1 <= args.mib <= 32 and 0 <= args.delay <= 3600):
        parser.error("expected 1–1000 rounds, 1–32 MiB and 0–3600 seconds between rounds")
    boot = str(UUID(args.boot_id_file.read_text(encoding="ascii").strip())).encode()
    hosts = args.known_hosts.resolve(strict=True)
    if not hosts.is_file():
        parser.error("expected a known_hosts file")
    size = args.mib * 1024**2
    ssh = ["ssh", "-T", "-b", str(args.bind), "-o", "BatchMode=yes",
           "-o", "StrictHostKeyChecking=yes", "-o", f'UserKnownHostsFile="{hosts.as_posix()}"',
           "-o", "ConnectTimeout=4", "-o", "Compression=no", "salami@192.168.77.2",
           command(args.mode, size)]
    changes = None
    for i in range(args.rounds):
        if i:
            time.sleep(args.delay)
        sent = os.urandom(size)
        start = time.monotonic()
        reply = subprocess.run(ssh, input=sent, stdout=subprocess.PIPE, timeout=90, check=True)
        changes = verify(reply.stdout, sent, boot, args.speed.encode(), args.mode, changes)
        print(f"PASS {i+1}/{args.rounds} {args.mode} {args.speed} {args.mib} MiB each way "
              f"carrier_changes={changes.decode()} {time.monotonic()-start:.3f}s", flush=True)


if __name__ == "__main__":
    main()
