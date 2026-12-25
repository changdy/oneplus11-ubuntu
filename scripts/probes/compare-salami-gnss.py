#!/usr/bin/python3 -I
"""PHB110 on-demand GNSS diagnostics. No locations, satellite IDs or raw measurements are printed.

Uses the installed salami3 helper for LOC transport, session lifetime and fix validation.
See qualcomm-linux/location-apis-qcom aa950a78 location_service_v02.{h,c}.
"""
import argparse
from collections import Counter, defaultdict
import importlib.machinery
import importlib.util
import json
import math
from pathlib import Path
import signal
import socket
import struct
import subprocess
import sys
import time


def load_helper(path):
    loader = importlib.machinery.SourceFileLoader("salami_gnss", str(path))
    spec = importlib.util.spec_from_loader(loader.name, loader)
    module = importlib.util.module_from_spec(spec)
    loader.exec_module(module)
    return module


SYSTEMS = {1: "GPS", 2: "GAL", 3: "SBAS", 4: "COMPASS", 5: "GLO", 6: "BDS", 7: "QZSS", 8: "NavIC"}
BAND_NAMES = ("L1CA", "L1C", "L2C", "L5Q", "G1", "G2", "E1", "E5a", "E5b",
              "B1I", "B1C", "B2I", "B2aI", "QZSS-L1CA", "QZSS-L1S", "QZSS-L2C",
              "QZSS-L5Q", "SBAS-L1", "NavIC-L5", "B2aQ", "B2bI", "B2bQ", "NavIC-L1", "QZSS-L1CB")
BANDS = {1 << i: name for i, name in enumerate(BAND_NAMES)}
# QMI LOC 0xce reports only B1 and B2 groups. It cannot identify B2a on its own.
RF_TAGS = {0x10: "L1", 0x11: "GLO_G1", 0x12: "BDS_B1", 0x13: "GAL_E1",
           0x14: "L2", 0x15: "GLO_G2", 0x16: "BDS_B2", 0x18: "L5", 0x19: "GAL_E5a"}
METRICS, MEASUREMENTS = 0x40000000000, 0x1000000
ENGINE_REPORTS = 0x0002000000000000 | 0x70
# Packed sizes include the one-byte frequency channel for expanded SV records.
LEGACY = struct.Struct("<IIHBIBfff")
EXPANDED = struct.Struct("<IIHBIBfffB")
MEAS_PREFIX = struct.Struct("<HBIHBBQQH")


def signal_label(system, mask):
    """Count a combined mask as one reported row, never as multiple satellites."""
    labels = [name for bit, name in BANDS.items() if bit & mask]
    unknown = mask >> len(BAND_NAMES)
    if unknown:
        labels.append(hex(unknown << len(BAND_NAMES)))
    return system + "/" + ("+".join(labels) or "unspecified")


class Statistics:
    def __init__(self):
        self.counts = Counter()
        self.listed = Counter()
        self.searching = Counter()
        self.nonzero_cn = Counter()
        self.tracked = Counter()
        self.bands = Counter()
        self.hist = Counter()
        self.sources = Counter()
        self.measurement_sources = Counter()
        self.engine_sources = Counter()
        self.agc_status = Counter()
        self.ranges = defaultdict(list)
        self.measurements = Counter()
        self.sv_signals = defaultdict(Counter)
        self.meas_signals = defaultdict(Counter)

    def satellite_info(self, fields):
        data = fields.get(17, fields.get(16))
        if data is None:
            self.counts["no_list"] += 1
            return
        row = EXPANDED if 17 in fields else LEGACY
        if not data or len(data) != 1 + data[0] * row.size:
            raise ValueError("unexpected satellite array")
        masks = fields.get(18, b"")
        aligned = (17 in fields and len(masks) == 1 + data[0] * 8 and masks[0] == data[0])
        if not aligned:
            self.counts["misaligned_masks" if masks else "missing_masks"] += 1
        listed, searching, tracks = Counter(), Counter(), set()
        for idx, (valid, system, sv, _, state, info, _, _, cn, *_) in enumerate(row.iter_unpack(data[1:])):
            name = SYSTEMS.get(system, "?") if valid & 1 else "?"
            listed[name] += 1
            band = struct.unpack_from("<Q", masks, 1 + idx * 8)[0] if aligned else 0
            sig = self.sv_signals[signal_label(name, band)]
            sig["listed"] += 1
            if valid & 8 and state == 2:
                searching[name] += 1
                sig["search"] += 1
            if valid & 128 and 0 < cn < 100:
                self.nonzero_cn[name] += 1
                sig["nonzero_cn"] += 1
                sig["peak_cn"] = max(sig["peak_cn"], round(cn, 1))
            if not valid & 8 or state != 3:
                continue
            sig["track"] += 1
            self.counts["track_rows"] += 1
            if (valid & 3) == 3 and sv:
                tracks.add((name, sv))
            else:
                self.counts["track_missing_id"] += 1
            if valid & 128 and 0 < cn < 100:
                self.ranges["track_cn0"].append(round(cn, 1))
            if valid & 16 and info & 1:
                self.counts["track_with_ephemeris"] += 1
            if band:
                self.bands[BANDS.get(band, hex(band))] += 1
        self.listed |= listed
        self.searching |= searching
        self.tracked |= Counter(name for name, _ in tracks)
        self.hist[len(tracks)] += 1

    def measurement(self, fields):
        # Only the validity bits and signal state are retained. No pseudoranges or time tags.
        self.measurements["reports"] += 1
        system = fields.get(3, b"")
        name = SYSTEMS.get(int.from_bytes(system, "little"), "?") if len(system) == 4 else "?"
        mask = fields.get(0x1e, b"")
        sig = self.meas_signals[signal_label(name, int.from_bytes(mask, "little") if len(mask) == 8 else 0)]
        sig["reports"] += 1
        clock = fields.get(0x1a, b"")
        if len(clock) == 17:
            self.measurement_sources[struct.unpack_from("<I", clock, 13)[0]] += 1
        for tag in (0x1b, 0x2e):
            if tag in fields:
                self.measurement_rows(fields[tag], sig)

    def measurement_rows(self, data, sig):
        if not data or len(data) != 1 + data[0] * 90:
            self.measurements["unknown_layout"] += 1
            return
        for pos in range(1, len(data), 90):
            _, _, state, _, _, info, valid, status, cn = MEAS_PREFIX.unpack_from(data, pos)
            sig["rows"] += 1
            if 0 < cn < 1000:
                sig["nonzero_cn"] += 1
                sig["peak_cn"] = max(sig["peak_cn"], cn / 10)
            if state != 3:
                continue
            sig["track"] += 1
            sig["fresh_known_ms"] += (valid & status & 0x08000004) == 0x08000004
            self.measurements["track_rows"] += 1
            self.measurements["ephemeris"] += bool(info & 1)
            for bit, name in ((1, "sub_ms"), (4, "known_ms"), (8, "bit_edge"), (0x08000000, "fresh")):
                self.measurements[name + "_reported"] += bool(valid & bit)
                self.measurements[name] += bool(valid & status & bit)

    def observe(self, msg, fields, gps):
        if msg == 0x25:
            self.satellite_info(fields)
        elif msg == 0x86:
            self.measurement(fields)
            if 0x43 in fields:
                self.agc_status[gps.value(fields, 0x43, "I")] += 1
            if 0x3f in fields:
                self.ranges["meas_jammed_band_count"].append(gps.value(fields, 0x3f, "Q").bit_count())
        elif msg in (0x28, 0x29, 0x2a):
            self.counts[{0x28: "time_requests", 0x29: "orbit_requests", 0x2a: "position_requests"}[msg]] += 1
        elif msg == 0xe6:
            # Skip all previous position data and per-SV masks. Keep only aggregate counts.
            self.counts["engine_reports"] += 1
            if 0x12 in fields:
                self.engine_sources[gps.value(fields, 0x12, "I")] += 1
            if 0x19 in fields:
                self.ranges["engine_jammed_band_count"].append(gps.value(fields, 0x19, "Q").bit_count())
            unc = gps.value(fields, 0x13, "f")
            if unc is not None and math.isfinite(unc) and unc >= 0:
                self.ranges["engine_unc_ms"].append(round(unc, 3))
            for start, kind in ((0x2f, "xtra"), (0x36, "eph")):
                for tag, name in enumerate(("GPS", "GLO", "BDS", "GAL", "QZSS", "NavIC"), start):
                    if tag in fields:
                        mask = int.from_bytes(fields[tag], "little")
                        self.ranges[kind + "_" + name].append(mask.bit_count())
        elif msg == 0x24 and fields.get(2) == bytes([gps.SESSION]):
            src = gps.value(fields, 0x29, "I")
            if src is not None:
                self.sources[src] += 1
            unc = gps.value(fields, 0x28, "f")
            if unc is not None and math.isfinite(unc) and unc >= 0:
                self.ranges["time_unc_ms"].append(round(unc, 3))
        elif msg == 0xce:
            self.counts["rf_reports"] += 1
            for tag, name in ((2, "band1_gain_db"), (0x17, "band5_gain_db")):
                if len(fields.get(tag, b"")) == 4:
                    self.ranges[name].append(gps.value(fields, tag, "i"))
            for tag, name in RF_TAGS.items():
                if len(fields.get(tag, b"")) == 8:
                    i, q, power = struct.unpack("<HHi", fields[tag])
                    self.ranges[name + "_bp"].extend((i, q))
                    self.ranges[name + "_power_raw"].append(power)

    def summary(self):
        return dict(counts=self.counts, max_listed=self.listed, max_tracked=self.tracked,
                    max_searching=self.searching, nonzero_cn_rows=self.nonzero_cn,
                    track_band_rows=self.bands, simultaneous_unique_hist=self.hist,
                    sv_signal_rows=self.sv_signals, measurement_signals=self.meas_signals,
                    max_unique=max(self.hist, default=None), time_sources=self.sources,
                    engine_time_sources=self.engine_sources, agc_status=self.agc_status,
                    min_max={k: [min(v), max(v)] for k, v in self.ranges.items()},
                    measurements=self.measurements, measurement_time_sources=self.measurement_sources)


def query(loc, gps):
    result = {}
    # GET only. 0x88 controls measurement reports, not constellation activation.
    for msg, key in ((0xbf, "constellation_status"), (0xe1, "secondary_mask"),
                     (0xb7, "blacklist_bits_set"), (0xd8, "min_elevation_deg"), (0x41, "low_power")):
        try:
            fields = loc.request(msg, gps.field(1, "I", 1) if msg == 0xd8 else b"")
            if msg in (0xbf, 0xb7):
                names = (("GPS", "GLO", "BDS", "QZSS", "GAL", "NavIC") if msg == 0xbf else
                         ("GLO", "BDS", "QZSS", "GAL", "SBAS", "NavIC", "GPS"))
                result[key] = {}
                for tag, name in enumerate(names, 16):
                    val = gps.value(fields, tag, "I" if msg == 0xbf else "Q")
                    if val is not None:
                        result[key][name] = val if msg == 0xbf else val.bit_count()
            else:
                result[key] = gps.value(fields, 16, "Q" if msg == 0xe1 else "B")
        except (RuntimeError, TimeoutError) as exc:
            result[key] = str(exc)
    return result


def tracking_request(gps, data, args):
    if args.final_only:
        # LocApiV02 high accuracy, periodic fixes at 1 Hz, altitude assumption field
        # disabled, INTERMEDIATE_POS=0. This does not switch to network assistance.
        fields = gps.unpack(data)
        fields[0x12] = struct.pack("<I", 2)
        fields[0x15] = struct.pack("<I", 2)
        fields[0x16] = fields[0x13]
        data = b"".join(gps.tlv(tag, value) for tag, value in fields.items())
    if args.full_power:
        data += gps.field(0x1a, "II", 1, 0)
    return data


def final_only_follow(gps, loc, seconds):
    # With progress reports disabled, a healthy stream can have no positions.
    start = last = time.monotonic()
    fixes = reports = 0
    first = None
    while time.monotonic() - start < seconds:
        packet = loc.receive(0.5)
        if time.monotonic() - last > 25:
            raise TimeoutError("GNSS report stream stopped")
        if not packet or packet[0] != 4 or packet[2] not in (0x24, 0x25):
            continue
        if packet[2] == 0x25:
            last = time.monotonic()
            continue
        report = gps.nmea(packet[3], time.time())
        if report:
            last = time.monotonic()
            reports += 1
            if report[0]:
                fixes += 1
                if first is None:
                    first = round(last - start, 1)
    print(f"reports={reports} fixes={fixes} ttff_s={first}")
    return 0 if fixes else 2


def monitor(gps, stats, args):
    class Monitor(gps.Loc):
        def register(self, mask):
            super().register(mask | METRICS | (MEASUREMENTS if args.measurements else 0)
                             | (ENGINE_REPORTS if args.engine else 0))
            if args.measurements:
                # Subscribe to measurement reports for this AFW client. No persistent settings.
                self.subscribed = True
                self.request(0x88, gps.field(16, "Q", 0x1f))

        def request(self, message, data=b"", wait_indication=True):
            if message == 0x22:
                data = tracking_request(gps, data, args)
            return super().request(message, data, wait_indication)

        def receive(self, timeout):
            packet = super().receive(timeout)
            if packet and packet[0] == 4:
                try:
                    stats.observe(packet[2], packet[3], gps)
                except (ValueError, struct.error):
                    # An optional field with a new layout must not disrupt STOP or relock.
                    stats.counts["decode_errors"] += 1
            return packet

    loc = Monitor()
    try:
        if loc.lock() != gps.ALL:
            raise RuntimeError("Expected idle GNSS engine")
        if args.config:
            gps.Loc.register(loc, 0)
            print(json.dumps(query(loc, gps), sort_keys=True))
            return 0
        original_follow = gps.follow
        try:
            if args.final_only:
                # Only this probe's private Python module is affected.
                gps.follow = lambda loc, seconds: final_only_follow(gps, loc, seconds)
            return gps.session(loc, args.seconds)
        finally:
            gps.follow = original_follow
            if getattr(loc, "subscribed", False):
                loc.request(0x88, gps.field(16, "Q", 0))
            if loc.lock() != gps.ALL:
                raise RuntimeError("Check engine lock after probe")
    finally:
        loc.sock.close()


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    mode = ap.add_mutually_exclusive_group(required=True)
    mode.add_argument("--config", action="store_true", help="Read settings without starting GNSS")
    mode.add_argument("--seconds", type=int, help="Run a 5 to 300 second session")
    ap.add_argument("--full-power", action="store_true", help="Request non-DPO mode in this session")
    ap.add_argument("--final-only", action="store_true", help="Test Qualcomm-style final position requests")
    ap.add_argument("--measurements", action="store_true", help="Count measurement quality flags")
    ap.add_argument("--engine", action="store_true", help="Summarize engine clock and assistance status")
    args = ap.parse_args()
    if args.config and (args.full_power or args.measurements or args.engine or args.final_only):
        ap.error("session options require --seconds")
    if not args.config and not 5 <= args.seconds <= 300:
        ap.error("duration must be 5 to 300 seconds")
    if b"oneplus,salami" not in Path("/proc/device-tree/compatible").read_bytes().split(b"\0"):
        raise RuntimeError("Expected OnePlus 11")
    gps = load_helper("/usr/lib/salami/gnss")
    for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
        signal.signal(sig, gps.terminate)
    with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as guard:
        guard.bind("\0salami-qmi-loc-v2")
        path, = json.loads(subprocess.check_output(["mmcli", "-L", "-J"], timeout=5))["modem-list"]
        bus = "org.freedesktop.ModemManager1"
        for interface, prop, allowed in (("Location", "Enabled", {"u 0", "u 9"}), ("Voice", "Calls", {"ao 0"})):
            current = subprocess.check_output(["busctl", "--system", "get-property", bus, path,
                                               bus + ".Modem." + interface, prop], timeout=5, text=True)
            if current.strip() not in allowed:
                raise RuntimeError("Expected idle PHB110 without GPS requests or calls")
        stats = Statistics()
        result = monitor(gps, stats, args)
        if not args.config:
            print(json.dumps(dict(stats.summary(), full_power=args.full_power, seconds=args.seconds,
                                  final_only=args.final_only),
                             sort_keys=True))
        return result


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (RuntimeError, OSError, ValueError, KeyError, struct.error, subprocess.SubprocessError) as exc:
        print("Diagnostic failed:", str(exc) if isinstance(exc, RuntimeError) else type(exc).__name__,
              file=sys.stderr)
        sys.exit(1)
