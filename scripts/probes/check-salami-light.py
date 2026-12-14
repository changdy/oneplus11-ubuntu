#!/usr/bin/env python3
"""Watch a single SSC light subscription without changing the screen or flash."""

import argparse
from datetime import datetime
from decimal import Decimal
import os
import re
import subprocess
import sys
import time


LUX = re.compile(rb"Light sensor measurement: ([0-9]+(?:\.[0-9]+)?) Lux\r?\n")
DIRECT = re.compile(rb"SSC light event ([1-9][0-9]{0,19}) ns ([0-9]+(?:\.[0-9]+)?) Lux\r?\n")
NO_SERVICE = b"Unable to initialize light sensor: SSC QMI Service not found"


def collect(stream, emit=print, clock=time.monotonic_ns, *, direct=False):
    first = None
    last_event = 0
    count = 0
    for line in stream:
        if line.startswith(b"SSC direct "):
            emit(line.decode("utf-8", "replace").rstrip(), file=sys.stderr, flush=True)
            continue
        if line.rstrip(b"\r\n") == NO_SERVICE:
            emit("SSC QMI service 400 is unavailable", file=sys.stderr)
            return 2
        match = (DIRECT if direct else LUX).fullmatch(line)
        if not match:
            continue
        if direct:
            now = int(match[1])
            if not last_event < now < (1 << 64):
                continue
            last_event = now
            event_label = f" event_ns={now}"
        else:
            now = clock()
            event_label = ""
        value = Decimal(match[2 if direct else 1].decode("ascii"))
        stamp = datetime.now().astimezone().isoformat(timespec="milliseconds")
        count += 1
        if first is None:
            first = now, value
        elapsed = now - first[0]
        emit(f"{stamp} +{elapsed / 1e9:.3f}s {value} lux{event_label}", flush=True)
        # Prefer the timestamp from the channel over the arrival time in a pipe.
        if elapsed >= 1_000_000_000 and value != first[1]:
            emit(f"PASS {first[1]} -> {value} lux ({count} samples)", flush=True)
            return 0
    if not count:
        emit("No SSC light measurements received", file=sys.stderr)
        return 2
    emit(f"No confirmed change in {count} samples", file=sys.stderr)
    return 1


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--seconds", type=int, default=120)
    parser.add_argument("--ssccli", default="ssccli")
    parser.add_argument("--direct-root", help="use the PHB110 direct listener with this private tree")
    args = parser.parse_args()
    if not 2 <= args.seconds <= 86400:
        parser.error("--seconds must be between 2 and 86400")

    # libssc uses GLib timeouts. Bound discovery and shutdown separately.
    cmd = ["timeout", "-k", "2", str(args.seconds + 8), "stdbuf", "-oL",
           args.ssccli, "--sensor=light", f"--timeout={args.seconds}"]
    env = dict(os.environ, LC_ALL="C")
    if args.direct_root:
        exe = os.path.join(os.path.dirname(os.path.realpath(__file__)), "salami-ssc-direct")
        env["SALAMI_LIGHT_SECONDS"] = str(args.seconds)
        cmd = ["timeout", "-k", "2", str(args.seconds + 35), exe,
               "-f", "/dev/fastrpc-adsp", "-d", "adsp", "-s", "-R", args.direct_root]
    with subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, env=env) as child:
        try:
            result = collect(child.stdout, direct=bool(args.direct_root))
            if result and child.wait() != 0:
                return 2
            return result
        finally:
            if child.poll() is None:
                child.terminate()
                try:
                    child.wait(timeout=4)
                except subprocess.TimeoutExpired:
                    child.kill()


if __name__ == "__main__":
    sys.exit(main())
