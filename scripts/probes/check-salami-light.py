#!/usr/bin/env python3
"""Measure ambient light or survey independent SSC sensors without changing the scene."""

import argparse
from datetime import datetime
from decimal import Decimal
import math
import os
import re
import subprocess
import sys
import time


LUX = re.compile(rb"Light sensor measurement: ([0-9]+(?:\.[0-9]+)?) Lux\r?\n")
DIRECT = re.compile(rb"SSC light event ([1-9][0-9]{0,19}) ns ([0-9]+(?:\.[0-9]+)?) Lux\r?\n")
NO_SERVICE = b"Unable to initialize light sensor: SSC QMI Service not found"


class LightChange:
    """Keep the earliest pair of different values as possible baselines."""

    def __init__(self):
        self.first = self.changed = self.confirmed = None

    def add(self, now, value):
        if self.first is None:
            self.first = now, value
        elif self.changed is None and value != self.first[1]:
            self.changed = now, value
        previous = self.first if value != self.first[1] else self.changed
        if previous is not None and now - previous[0] >= 1_000_000_000:
            if self.confirmed is None:
                self.confirmed = previous, (now, value)
            return previous[1], value


def collect(stream, emit=print, clock=time.monotonic_ns, *, direct=False):
    light = LightChange()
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
        pair = light.add(now, value)
        elapsed = now - light.first[0]
        emit(f"{stamp} +{elapsed / 1e9:.3f}s {value} lux{event_label}", flush=True)
        if pair:
            emit(f"PASS {pair[0]} -> {value} lux ({count} samples)", flush=True)
            return 0
    if not count:
        emit("No SSC light measurements received", file=sys.stderr)
        return 2
    emit(f"No confirmed change in {count} samples", file=sys.stderr)
    return 1


LIGHTS = ("ambient_light", "ambient_light_rear")
UNITS = {"accel": "m/s²", "gyro": "rad/s", "mag": "µT"}
CLI_NAMES = {"ambient_light": "light", "accel": "accelerometer", "gyro": "gyroscope",
             "mag": "magnetometer", "proximity": "proximity"}
NUMBER = rb"(-?[0-9]+(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?)"
XYZ = re.compile(rb" ".join([NUMBER] * 3) + rb" status=[123]")
# This ssccli prints "m/s" even for gyroscope. Preserve the numbers, but
# don't assign an angular unit to its unverified output.
CLI_UNITS = {"accel": "m/s²", "gyro": "m/s", "mag": "μT"}
CLI_XYZ = re.compile(rb"X=" + NUMBER + rb" Y=" + NUMBER + rb" Z=" + NUMBER)


def boot_record(message):
    """Best effort only. Do not stall discovery or sample delivery on journal I/O."""
    import socket
    if "\n" in message or "\r" in message or len(message) > 320:
        return
    packet = f"SYSLOG_IDENTIFIER=salami-ssc-once\nMESSAGE={message}\n".encode()
    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as sock:
            sock.setblocking(False)
            sock.sendto(packet, "/run/systemd/journal/socket")
    except OSError:
        pass


class Survey:
    """Discovery, usable samples and temporal evidence are separate facts."""

    def __init__(self, emit=print, *, record=None):
        self.emit = emit
        self.record = record
        self.reported = set()
        self.light = {name: LightChange() for name in LIGHTS}
        self.count = dict.fromkeys((*LIGHTS, *UNITS, "proximity"), 0)
        self.first, self.last, self.pairs = {}, {}, {}
        self.discovery = dict.fromkeys(self.count, "no reply")
        self.source = None

    def note(self, key, message):
        if self.record and key not in self.reported:
            self.record(message)
            self.reported.add(key)

    def add(self, name, stamp, reading, *, direct):
        if not self.last.get(name, -1) < stamp < 1 << 64:
            return
        if name in LIGHTS:
            if not re.fullmatch(rb"[0-9]+(?:\.[0-9]+)? lux", reading):
                return
            value = Decimal(reading.split()[0].decode("ascii"))
            pair = self.light[name].add(stamp, value)
            if pair:
                self.pairs.setdefault(name, pair)
            text = f"{value} lux"
        elif name in UNITS:
            if not direct:
                suffix = b" " + CLI_UNITS[name].encode()
                if not reading.endswith(suffix):
                    return
                reading = reading[:-len(suffix)]
            match = (XYZ if direct else CLI_XYZ).fullmatch(reading)
            if not match or not all(math.isfinite(float(v)) for v in match.groups()):
                return
            unit = "raw (ssccli unit unverified)" if name == "gyro" and not direct else UNITS[name]
            text = " ".join(v.decode("ascii") for v in match.groups()) + " " + unit
        elif name == "proximity":
            if not re.fullmatch(rb"(near|far) status=[123]" if direct else rb"near|far", reading):
                return
            text = reading.split()[0].decode("ascii")
        else:
            return
        if direct and name not in LIGHTS:
            text += " " + reading.split()[-1].decode("ascii")
        self.count[name] += 1
        self.first.setdefault(name, stamp)
        self.last[name] = stamp
        label = "event_ns" if direct else "received_ns"
        wall = datetime.now().astimezone().isoformat(timespec="milliseconds")
        self.emit(f"{wall} {name} {label}={stamp} {text}", flush=True)
        # Retain key observations as they happen, even if the next channel
        # stalls or a recovery boot discards /run. Never forward raw output.
        point = f"{name} {label}={stamp} {text}"
        self.note((name, "first"), f"first {point}")
        if name in self.pairs:
            (t1, a), (t2, b) = self.light[name].confirmed
            self.note((name, "pair"), f"lux_changed {name} {label}={t1},{t2} lux={a},{b}")
        elif name in UNITS and stamp - self.first[name] >= 1_000_000_000:
            self.note((name, "span"), f"vector_stream {point} first_ns={self.first[name]}")

    def direct(self, stream):
        for line in stream:
            # USB SSH logs saved by PowerShell use CRLF. Preserve the strict
            # newline requirement so interrupted records still cannot pass.
            if line.endswith(b"\r\n"):
                line = line[:-2] + b"\n"
            if line.startswith(b"SSC direct "):
                self.emit(line.decode("utf-8", "replace").rstrip(), flush=True)
                found = re.fullmatch(rb"SSC direct (\w+) SUID list (empty|nonempty)\n", line)
                if found:
                    name, state = (part.decode() for part in found.groups())
                    self.discovery[name] = state
                    if name in self.count or name in ("registry", "timer", "interrupt",
                                                       "data_acquisition_engine", "async_com_port"):
                        self.note((name, state), f"discovery {name} {state}")
                worker = re.fullmatch(rb"SSC direct worker boottime=([0-9]+\.[0-9]{9}) s\n", line)
                if worker:
                    self.note("worker", f"worker boottime={worker[1].decode()} s")
                read = re.fullmatch(
                    rb"SSC direct file_read (vendor_config|registry_index|sns_irq|dae|sns_cm|"
                    rb"default_sensors|alsps_platform\.config|cct_rear_platform\.config) "
                    rb"boottime=([0-9]+\.[0-9]{9}) s\n", line)
                if read:
                    self.note(("read", read[1]), f"file_read {read[1].decode()} boottime={read[2].decode()} s")
                selected = re.fullmatch(rb"SSC direct source (\w+)\n", line)
                if selected:
                    self.source = selected[1].decode()
                continue
            evt = re.fullmatch(rb"SSC reading (\w+) ([1-9][0-9]{0,19}) (.+)\n", line)
            if evt and evt[1].decode() == self.source and self.discovery.get(self.source) == "nonempty":
                self.add(self.source, int(evt[2]), evt[3], direct=True)

    def qmi(self, name, stream, clock=time.monotonic_ns):
        self.discovery[name] = "libssc"
        prefix = (CLI_NAMES[name].capitalize() + " sensor measurement: ").encode()
        for line in stream:
            if line.startswith(prefix) and line.endswith(b"\n"):
                reading = line[len(prefix):].strip()
                if name not in UNITS:
                    reading = reading.lower()
                self.add(name, clock(), reading, direct=False)

    def summary(self):
        verified = set()
        for name, count in self.count.items():
            span = self.last.get(name, 0) - self.first.get(name, 0)
            detail = ""
            if not count:
                result = "no_samples"
            elif name in self.pairs:
                a, b = self.pairs[name]
                detail = f" changed={a}->{b} lux"
                result = "lux_changed"
                verified.add(name)
            elif name in LIGHTS:
                result = "change_unconfirmed"
            elif name == "proximity":
                result = "state_received"
                verified.add(name)
            elif span >= 1_000_000_000:
                result = "vector_stream"
                verified.add(name)
            else:
                result = "short_stream"
            summary = (f"{name} discovery={self.discovery[name]} samples={count} span_ns={span} "
                       f"result={result}{detail}")
            self.emit(summary, flush=True)
            self.note((name, "summary"), summary)
        if not any(self.count.values()):
            return 2
        return 0 if verified.issuperset(UNITS) and "proximity" in verified and self.pairs else 1


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--seconds", type=int, default=120)
    parser.add_argument("--ssccli", default="ssccli")
    parser.add_argument("--direct-root", help="use the PHB110 direct listener with this private tree")
    parser.add_argument("--survey", action="store_true", help="sample the six PHB110 sources separately")
    parser.add_argument("--direct-input", action="store_true",
                        help="parse the direct survey pipe without starting a second client")
    parser.add_argument("--boot-evidence", action="store_true",
                        help="send limited survey milestones to the local system journal")
    args = parser.parse_args()
    if args.boot_evidence and not args.survey:
        parser.error("--boot-evidence requires --survey")
    record = boot_record if args.boot_evidence else None
    if args.direct_input:
        if not args.survey or args.direct_root:
            parser.error("--direct-input requires --survey without --direct-root")
        survey = Survey(record=record)
        survey.direct(sys.stdin.buffer)
        return survey.summary()
    limit = 60 if args.survey else 3600 if args.direct_root else 86400
    if not 2 <= args.seconds <= limit:
        parser.error(f"--seconds must be between 2 and {limit}")

    # libssc uses GLib timeouts. Bound discovery and shutdown separately.
    cmd = ["timeout", "-k", "2", str(args.seconds + 8), "stdbuf", "-oL",
           args.ssccli, "--sensor=light", f"--timeout={args.seconds}"]
    env = dict(os.environ, LC_ALL="C")
    env.pop("SALAMI_SSC_SURVEY", None)
    if args.survey and not args.direct_root:
        survey = Survey(record=record)
        survey.discovery["ambient_light_rear"] = "not exposed by ssccli"
        failed = False
        for name, cli_name in CLI_NAMES.items():
            cmd = ["timeout", "-k", "2", str(args.seconds + 8), "stdbuf", "-oL",
                   args.ssccli, f"--sensor={cli_name}", f"--timeout={args.seconds}"]
            with subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, env=env) as child:
                survey.qmi(name, child.stdout)
                if child.wait():
                    failed = True
                    print(f"{name} libssc failed", file=sys.stderr)
        result = survey.summary()
        return 2 if failed else result
    if args.direct_root:
        exe = os.path.join(os.path.dirname(os.path.realpath(__file__)), "salami-ssc-direct")
        env["SALAMI_LIGHT_SECONDS"] = str(args.seconds)
        # Allow up to 120 seconds for SUID discovery before sampling.
        budget = args.seconds + 140
        if args.survey:
            env["SALAMI_SSC_SURVEY"] = "1"
            budget = args.seconds * 7 + 50
        cmd = ["timeout", "-k", "2", str(budget), exe,
               "-f", "/dev/fastrpc-adsp", "-d", "adsp", "-s", "-R", args.direct_root]
    with subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, env=env) as child:
        try:
            if args.survey:
                survey = Survey(record=record)
                survey.direct(child.stdout)
                result = survey.summary()
                return 2 if child.wait() else result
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
