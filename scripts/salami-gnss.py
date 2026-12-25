#!/usr/bin/python3 -I
"""PHB110 QMI LOC v2. The default test never prints coordinates.

Only the ModemManager child mode writes NMEA, to its parent's private pipe.
Wire layout: Qualcomm location_service_v02.h, libqmi 1.38 qmi-service-loc.json.
AFW and XTRA sequencing follows the OnePlus Negroni GNSS experiments.
"""
import argparse
import datetime
import json
import math
import os
from pathlib import Path
import re
import select
import signal
import socket
import stat
import struct
import subprocess
import sys
import tempfile
import time

SESSION = 97
ALL, MT = 4, 3
COARSE_POS_PATH = Path("/var/lib/salami/gnss-coarse-pos.json")
MAX_MANUAL_POS_AGE_S = 180 * 86400
MAX_GNSS_POS_AGE_S = 30 * 86400
HEADER = struct.Struct("<BHHH")
RESULT = struct.Struct("<HH")


def tlv(tag, data):
    return struct.pack("<BH", tag, len(data)) + data


def field(tag, fmt, *values):
    return tlv(tag, struct.pack("<" + fmt, *values))


def unpack(data):
    fields = {}
    while data:
        if len(data) < 3:
            raise ValueError("short TLV header")
        key, size = struct.unpack_from("<BH", data)
        if key in fields or size + 3 > len(data):
            raise ValueError("invalid TLV")
        fields[key], data = data[3:3 + size], data[3 + size:]
    return fields


def value(fields, key, fmt, default=None):
    return struct.unpack("<" + fmt, fields[key])[0] if key in fields else default


def endpoint():
    reply = subprocess.check_output(["/usr/bin/qrtr-lookup", "16"], timeout=4, text=True)
    ports = re.findall(r"^\s*16\s+2\s+0\s+0\s+(\d+)\b", reply, re.MULTILINE)
    if len(ports) != 1:
        raise RuntimeError("LOC v2 on QRTR node 0 unavailable")
    return 0, int(ports[0])


class Loc:
    def __init__(self):
        self.peer = endpoint()
        self.sock = socket.socket(socket.AF_QIPCRTR, socket.SOCK_DGRAM)
        self.tx = 0

    def receive(self, timeout):
        self.sock.settimeout(timeout)
        try:
            data, peer = self.sock.recvfrom(65535)
        except socket.timeout:
            return None
        if peer != self.peer or len(data) < HEADER.size:
            return None
        kind, tx, message, size = HEADER.unpack_from(data)
        if len(data) != size + HEADER.size:
            raise ValueError("invalid LOC frame size")
        return kind, tx, message, unpack(data[HEADER.size:])

    def request(self, message, data=b"", wait_indication=True):
        self.tx = self.tx % 65535 + 1
        self.sock.settimeout(2)
        self.sock.sendto(HEADER.pack(0, self.tx, message, len(data)) + data, self.peer)
        deadline = time.monotonic() + 4
        accepted, indication = False, None
        while time.monotonic() < deadline:
            packet = self.receive(0.25)
            if not packet:
                continue
            kind, tx, msg, fields = packet
            if msg != message:
                continue
            if kind == 2 and tx == self.tx:
                result, error = RESULT.unpack(fields[2])
                if result:
                    raise RuntimeError(f"QMI {msg:#x} error {error}")
                accepted = True
            elif kind == 4 and wait_indication:
                if value(fields, 1, "I") != 0:
                    raise RuntimeError(f"LOC {msg:#x} indication failed")
                indication = fields
            if accepted and (indication is not None or not wait_indication):
                return indication
        raise TimeoutError(f"LOC {message:#x} timed out")

    def register(self, mask):
        self.request(0x21, field(1, "Q", mask) + tlv(16, b"MM") +
                     field(17, "I", 1) + field(18, "B", 0), False)

    def lock(self):
        return value(self.request(0x3B), 16, "I")

    def set_lock(self, target):
        self.request(0x3A, field(1, "I", target))
        if self.lock() != target:
            raise RuntimeError("LOC lock verification failed")


def sentence(*fields):
    body = ",".join(fields)
    checksum = 0
    for byte in body.encode("ascii"):
        checksum ^= byte
    return "$" + body + f"*{checksum:02X}"


def degrees(number, width):
    # Round before splitting so a minute count never becomes 60.00000.
    deg, unit = divmod(round(abs(number) * 60 * 100000), 6000000)
    return f"{deg:0{width}d}{unit / 100000:08.5f}"


def nmea(f, now):
    """Return only completed, fresh satellite fixes. Never expose intermediate positions."""
    if f.get(2) != bytes([SESSION]):
        return None
    utc = value(f, 0x25, "Q", 0)
    # GeoClue 2.7.2 looks up the two GP talker keys literally, even for multi-GNSS fixes.
    valid_time = abs(now * 1000 - utc) <= 10000
    t = datetime.datetime.fromtimestamp(utc / 1000, datetime.timezone.utc) if valid_time else None
    clock = t.strftime("%H%M%S") + f".{utc % 1000:03d}" if t else ""
    day = t.strftime("%d%m%y") if t else ""
    lat = value(f, 16, "d", math.nan)
    lon = value(f, 17, "d", math.nan)
    valid = (valid_time and value(f, 1, "I") == 0 and
             value(f, 0x23, "I", 0) & 1 and abs(lat) <= 90 and abs(lon) <= 180)
    if not valid:
        return (False, sentence("GPGGA", clock, "", "", "", "", "0", "00", "", "", "", "", "", "", ""),
                sentence("GPRMC", clock, "V", "", "", "", "", "", "", day, "", "", "N"))
    coords = [degrees(lat, 2), "S" if lat < 0 else "N", degrees(lon, 3), "W" if lon < 0 else "E"]
    used = f.get(0x2C, b"")
    count = f"{used[0]:02d}" if used and len(used) == 1 + 2 * used[0] and used[0] <= 99 else ""
    hdop = struct.unpack("<fff", f[0x24])[1] if 0x24 in f else math.nan
    altitude = value(f, 0x1B, "f", math.nan)
    alt = f"{altitude:.1f}" if math.isfinite(altitude) and abs(altitude) < 100000 else ""
    gga = sentence("GPGGA", clock, *coords, "1", count, f"{hdop:.1f}" if 0 < hdop < 1000 else "",
                   alt, "M" if alt else "", "", "", "", "")
    speed = value(f, 0x18, "f", math.nan)
    course = value(f, 0x20, "f", math.nan)
    rmc = sentence("GPRMC", clock, "A", *coords, f"{speed / 0.514444:.1f}" if 0 <= speed < 1000 else "",
                   f"{course:.1f}" if 0 <= course < 360 else "", day, "", "", "A")
    return True, gga, rmc


def satellites(f):
    # Qualcomm's expandedSvList appends a byte to each legacy record.
    data = f.get(17, f.get(16, b"\0"))
    record = struct.Struct("<IIHBIBfff" + ("B" if 17 in f else ""))
    if not data or len(data) != 1 + data[0] * record.size:
        raise ValueError("invalid satellite list")
    tracking = peak = 0
    for row in record.iter_unpack(data[1:]):
        if row[0] & 8 and row[4] == 3:
            tracking += 1
            if row[0] & 128 and 0 < row[8] < 100:
                peak = max(peak, int(row[8]))
    return tracking, peak


def follow(loc, seconds):
    start = last_report = time.monotonic()
    reports = fixes = max_tracking = peak = 0
    first = None
    cached_pos = False
    if not seconds:
        print("READY", flush=True)
    last_packet = start
    while not seconds or time.monotonic() - start < seconds:
        if not seconds and select.select([sys.stdin], [], [], 0)[0]:
            # ModemManager closes its pipe on Stop and on process exit.
            return
        packet = loc.receive(0.5)
        if time.monotonic() - last_packet > 25:
            raise TimeoutError("LOC event stream stopped")
        if not packet or packet[0] != 4:
            continue
        _, _, msg, fields = packet
        if msg == 0x25:
            tracked, cn = satellites(fields)
            max_tracking, peak = max(max_tracking, tracked), max(peak, cn)
        elif msg == 0x24:
            report = nmea(fields, time.time())
            if not report:
                continue
            last_packet = time.monotonic()
            reports += 1
            if report[0]:
                fixes += 1
                if first is None:
                    first = round(last_packet - start, 1)
                if not cached_pos:
                    cached_pos = True
                    try:
                        save_coarse_pos(value(fields, 16, "d"), value(fields, 17, "d"),
                                        radius_m=5000.0, source="gnss")
                    except (OSError, ValueError):
                        pass
            if not seconds:
                print(report[1], report[2], sep="\n", flush=True)
        if seconds and time.monotonic() - last_report >= 20:
            last_report = time.monotonic()
            print(f"{last_report-start:.0f}s reports={reports} fixes={fixes} max_tracking={max_tracking}", flush=True)
    print(f"reports={reports} fixes={fixes} ttff_s={first} max_tracking={max_tracking} peak_cn0={peak or 'n/a'}")
    return 0 if fixes else 2


def ntp_uncertainty_ms():
    """Return NTP time uncertainty in ms when synchronized, else None."""
    try:
        synced = subprocess.check_output(
            ["/usr/bin/timedatectl", "show", "-p", "NTPSynchronized", "--value"],
            text=True, timeout=5
        ).strip()
    except (OSError, subprocess.SubprocessError):
        return None
    if synced != "yes":
        return None
    try:
        status = subprocess.check_output(
            ["/usr/bin/timedatectl", "timesync-status"],
            text=True, timeout=5
        )
        match = re.search(r"Root distance:\s*([0-9.]+)\s*(us|ms|s)\b", status)
        if match:
            val = float(match.group(1))
            unit = match.group(2)
            ms = val / 1000.0 if unit == "us" else (val * 1000.0 if unit == "s" else val)
            return max(25, min(500, int(math.ceil(ms)) + 15))
    except (OSError, subprocess.SubprocessError, ValueError):
        pass
    return 100


def inject_time(loc, require_sync=False, unc=None):
    if unc is None:
        unc = ntp_uncertainty_ms()
    if unc is None:
        if require_sync:
            raise RuntimeError("Wait for time synchronization")
        return None
    loc.request(0x38, field(1, "Q", int(time.time() * 1000)) + field(2, "I", unc))
    return unc


def save_coarse_pos(lat, lon, radius_m=10000.0, source="manual"):
    if source not in ("manual", "gnss"):
        raise ValueError("invalid coarse position source")
    if not (math.isfinite(lat) and math.isfinite(lon) and math.isfinite(radius_m)):
        raise ValueError("non-finite coarse position")
    if not (-90.0 <= lat <= 90.0 and -180.0 <= lon <= 180.0 and 1000.0 <= radius_m <= 200000.0):
        raise ValueError("coarse position out of range")
    if source == "gnss":
        lat = round(lat, 2)
        lon = round(lon, 2)
    entry = {
        "lat": float(lat),
        "lon": float(lon),
        "radius_m": float(radius_m),
        "timestamp": int(time.time()),
        "source": source,
    }
    COARSE_POS_PATH.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(dir=str(COARSE_POS_PATH.parent), prefix=".gnss-pos-")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            json.dump(entry, fh)
            fh.write("\n")
        os.chmod(tmp_name, 0o600)
        os.replace(tmp_name, COARSE_POS_PATH)
    except BaseException:
        try:
            os.unlink(tmp_name)
        except OSError:
            pass
        raise
    return entry


def load_coarse_pos(now=None):
    try:
        data = json.loads(COARSE_POS_PATH.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None
    if not isinstance(data, dict):
        return None
    try:
        lat = float(data["lat"])
        lon = float(data["lon"])
        radius_m = float(data["radius_m"])
        timestamp = int(data["timestamp"])
        source = data["source"]
    except (KeyError, TypeError, ValueError):
        return None
    if source not in ("manual", "gnss"):
        return None
    if not (math.isfinite(lat) and math.isfinite(lon) and math.isfinite(radius_m)):
        return None
    if not (-90.0 <= lat <= 90.0 and -180.0 <= lon <= 180.0 and 1000.0 <= radius_m <= 200000.0):
        return None
    ref_now = time.time() if now is None else now
    age_s = max(0, int(ref_now - timestamp))
    max_age = MAX_GNSS_POS_AGE_S if source == "gnss" else MAX_MANUAL_POS_AGE_S
    if age_s > max_age:
        return None
    return {
        "lat": lat,
        "lon": lon,
        "radius_m": radius_m,
        "timestamp": timestamp,
        "source": source,
        "age_s": age_s,
    }


def inject_position(loc, entry=None):
    entry = load_coarse_pos() if entry is None else entry
    if entry is None:
        return False
    source = entry["source"]
    reliability = 3 if source == "gnss" else 2  # MEDIUM for gnss, LOW for manual
    pos_source = 0 if source == "gnss" else 6   # GNSS or OTHER
    payload = (
        field(0x10, "d", entry["lat"]) +
        field(0x11, "d", entry["lon"]) +
        field(0x12, "f", float(entry["radius_m"])) +
        field(0x13, "B", 68) +
        field(0x14, "I", reliability) +
        field(0x1B, "Q", int(entry["timestamp"] * 1000)) +
        field(0x1C, "I", min(int(entry.get("age_s", 0) * 1000), 0x7FFFFFFF)) +
        field(0x1D, "I", pos_source)
    )
    loc.request(0x39, payload)
    return True


def refresh_xtra(loc, timeout=15, quiet=False):
    import hashlib
    import http.client
    import ssl
    start, hours = struct.unpack("<QH", loc.request(0x37)[16])
    if not start <= time.time() <= start + hours * 3600 - 43200:
        info = loc.request(0xB0, field(1, "I", 0))[2]
        if len(info) < 15 or not int.from_bytes(info[:4], "little") & 4 or not 1 <= info[14] <= 3:
            raise ValueError("Missing XTRA server list")
        pos = 15
        data = None
        context = ssl.create_default_context()
        for _ in range(info[14]):
            length = info[pos]
            pos += 1
            url = info[pos:pos + length]
            pos += length
            match = re.fullmatch(rb"https://(path[123]\.xtracloud\.net)(/xtra3Mgrbej\.bin)", url)
            if not match:
                continue
            conn = http.client.HTTPSConnection(match[1].decode(), timeout=timeout, context=context)
            try:
                conn.request("GET", match[2].decode())
                response = conn.getresponse()
                block = response.read(1048577)
                if (response.status == 200 and response.headers.get_content_type() == "application/octet-stream"
                        and 1024 <= len(block) <= 1048576):
                    data = block
                    break
            except (OSError, http.client.HTTPException):
                continue
            finally:
                conn.close()
        if not data:
            raise RuntimeError("No XTRA download from verified hosts")
        count = (len(data) + 1023) // 1024
        for part in range(1, count + 1):
            block = data[(part - 1) * 1024:part * 1024]
            response = loc.request(0xA7, field(1, "I", len(data)) + field(2, "H", count) +
                                   field(3, "H", part) + tlv(4, struct.pack("<H", len(block)) + block) +
                                   field(16, "I", 0))
            if value(response, 16, "H") != part:
                raise RuntimeError("XTRA part confirmation mismatch")
        if not quiet:
            print(f"XTRA parts={count} sha256={hashlib.sha256(data).hexdigest()}")
        start, hours = struct.unpack("<QH", loc.request(0x37)[16])
    end = start + hours * 3600
    if not start <= time.time() < end:
        raise RuntimeError("XTRA validity check failed")
    if not quiet:
        print("Valid until", datetime.datetime.fromtimestamp(end, datetime.timezone.utc).isoformat())
    return end


def auto_assist(loc):
    """Best-effort assistance on session start. Errors must never block GNSS."""
    try:
        inject_time(loc, require_sync=False)
    except (OSError, RuntimeError, TimeoutError, ValueError, subprocess.SubprocessError):
        pass
    try:
        refresh_xtra(loc, timeout=5, quiet=True)
    except (OSError, RuntimeError, TimeoutError, ValueError, subprocess.SubprocessError):
        pass
    try:
        inject_position(loc)
    except (OSError, RuntimeError, TimeoutError, ValueError, subprocess.SubprocessError):
        pass


def session(loc, seconds):
    sid = field(1, "B", SESSION)
    restore = started = False
    try:
        loc.register(3)  # PositionReport + GNSS SV Info, AP generates NMEA.
        auto_assist(loc)
        original = loc.lock()
        if original == ALL:
            restore = True
            loc.set_lock(MT)  # Local requests only. Leave network requests locked.
        elif original not in (1, MT):
            raise RuntimeError("unexpected GNSS lock, leaving it unchanged")
        started = True
        loc.request(0x22, sid + field(16, "I", 1) + field(17, "I", 3) +
                    field(18, "I", 1) + field(19, "I", 1000), False)
        return follow(loc, seconds)
    finally:
        for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
            signal.signal(sig, signal.SIG_IGN)
        try:
            if started:
                loc.request(0x23, sid, False)
        finally:
            if restore:
                loc.set_lock(ALL)


def assist(loc):
    """Manual, NTP-synchronized time, XTRA, and optional coarse position update."""
    unc = ntp_uncertainty_ms()
    if unc is None:
        raise RuntimeError("Wait for time synchronization")
    loc.register(0)
    inject_time(loc, require_sync=True, unc=unc)
    refresh_xtra(loc, timeout=15, quiet=False)
    try:
        entry = load_coarse_pos()
        if entry is not None and inject_position(loc, entry):
            print(f"Coarse position injected (radius={int(entry['radius_m'])}m)")
    except (OSError, RuntimeError, TimeoutError, ValueError):
        pass
    return 0


def terminate(*_):
    raise SystemExit(1)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--seconds", type=int, help="1-600 seconds, aggregate diagnostics only")
    mode.add_argument("--assist", action="store_true", help="update time, XTRA and coarse position without starting GNSS")
    mode.add_argument("--set-coarse-pos", nargs=2, type=float, metavar=("LAT", "LON"),
                      help="save local coarse position (0600) and inject into GNSS engine")
    mode.add_argument("--clear-coarse-pos", action="store_true", help="delete local coarse position cache")
    mode.add_argument("--mm", action="store_true", help=argparse.SUPPRESS)
    parser.add_argument("--radius-m", type=float, default=None,
                        help="coarse position horizontal uncertainty radius in meters (default 10000)")
    args = parser.parse_args()
    if args.radius_m is not None and args.set_coarse_pos is None:
        parser.error("--radius-m can only be used with --set-coarse-pos")
    if args.seconds is not None and not 1 <= args.seconds <= 600:
        parser.error("test duration must be between 1 and 600 seconds")
    if args.mm and (os.geteuid() != 0 or not all(stat.S_ISFIFO(os.fstat(i).st_mode) for i in (0, 1))):
        parser.error("ModemManager mode needs private pipes")
    if args.clear_coarse_pos:
        try:
            COARSE_POS_PATH.unlink()
        except FileNotFoundError:
            pass
        print("Coarse position cleared")
        return 0
    if b"oneplus,salami" not in Path("/proc/device-tree/compatible").read_bytes().split(b"\0"):
        raise RuntimeError("Expected OnePlus 11")
    for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
        signal.signal(sig, terminate)
    # Serialize our sessions, including test runs. A process exit releases the socket.
    with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as guard:
        guard.bind("\0salami-qmi-loc-v2")
        loc = Loc()
        try:
            if args.set_coarse_pos is not None:
                radius_m = 10000.0 if args.radius_m is None else args.radius_m
                entry = save_coarse_pos(args.set_coarse_pos[0], args.set_coarse_pos[1],
                                        radius_m=radius_m, source="manual")
                loc.register(0)
                try:
                    inject_time(loc, require_sync=False)
                except (OSError, RuntimeError, TimeoutError, ValueError, subprocess.SubprocessError):
                    pass
                inject_position(loc, entry)
                print(f"Coarse position saved (radius={int(entry['radius_m'])}m) and injected")
                return 0
            return assist(loc) if args.assist else session(loc, args.seconds)
        finally:
            loc.sock.close()


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (RuntimeError, OSError, ValueError, KeyError, IndexError, struct.error, subprocess.SubprocessError) as exc:
        print(f"GNSS failure: {type(exc).__name__}" + (f" {exc}" if isinstance(exc, RuntimeError) else ""),
              file=sys.stderr)
        sys.exit(1)
