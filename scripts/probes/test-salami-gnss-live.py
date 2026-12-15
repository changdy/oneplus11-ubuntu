#!/usr/bin/python3
"""Exercise the installed PHB110 ModemManager location sources, without logging coordinates."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import time
from gi.repository import Gio, GLib

BUS = "org.freedesktop.ModemManager1"
LOCATION = BUS + ".Modem.Location"
GPS_RAW, GPS_NMEA = 2, 4


def check(condition, message):
    if not condition:
        raise RuntimeError(message)


def engine():
    return subprocess.check_output(["qmicli", "-d", "qrtr://0", "--loc-get-engine-lock"],
                                   text=True, timeout=8).strip().split()[-1]


def inspect(traces):
    """Return sentence types and a boolean. Keep all fields in this process."""
    rows = {}
    for line in traces.splitlines():
        if not line.startswith(("$GPGGA,", "$GPRMC,")):
            continue
        body, checkbyte = line[1:].rsplit("*", 1)
        crc = 0
        for byte in body.encode("ascii"):
            crc ^= byte
        check(f"{crc:02X}" == checkbyte, "NMEA checksum mismatch")
        items = body.split(",")
        rows[items[0][2:]] = items
    if not {"GGA", "RMC"} <= rows.keys():
        return False, False
    gga, rmc = rows["GGA"], rows["RMC"]
    if gga[6] == "0":
        check(not any(gga[2:6]), "coordinates present in invalid GGA")
    if rmc[2] == "V":
        check(not any(rmc[3:7]), "coordinates present in invalid RMC")
    return True, bool(gga[1] and gga[1] == rmc[1] and gga[6] == "1" and rmc[2] == "A"
                      and all(gga[2:6]) and gga[2:6] == rmc[3:7])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--seconds", type=int, default=12)
    args = parser.parse_args()
    check(5 <= args.seconds <= 600, "duration must be between 5 and 600 seconds")
    check(os.geteuid() == 0 and b"oneplus,salami" in Path("/proc/device-tree/compatible").read_bytes().split(b"\0"),
          "run as root on Salami")
    path, = json.loads(subprocess.check_output(["mmcli", "-L", "-J"]))["modem-list"]
    conn = Gio.bus_get_sync(Gio.BusType.SYSTEM, None)

    def call(iface, method, params=None):
        return conn.call_sync(BUS, path, iface, method, params, None, Gio.DBusCallFlags.NO_AUTO_START,
                              30000, None).unpack()

    def prop(name, iface=LOCATION):
        return call("org.freedesktop.DBus.Properties", "Get", GLib.Variant("(ss)", (iface, name)))[0]

    check(not prop("Calls", BUS + ".Modem.Voice"), "call in progress")
    initial, mask = prop("Enabled"), prop("Capabilities")
    check((mask & 6) == 6 and not (initial & 6), "GPS missing or already in use")
    check(not prop("SignalsLocation"), "another location subscriber is active")
    check(engine() == "all", "unexpected starting policy")
    print(f"capabilities={mask} initial={initial}", flush=True)

    def setup(bits):
        call(LOCATION, "Setup", GLib.Variant("(ub)", (initial | bits, False)))
        check(prop("Enabled") == initial | bits, "source mask mismatch")

    try:
        start = time.monotonic()
        setup(GPS_NMEA)
        check(engine() == "mt", "GNSS did not start for NMEA")
        setup(GPS_NMEA | GPS_RAW)
        pairs = fixes = raw = 0
        while time.monotonic() - start < args.seconds:
            location, = call(LOCATION, "GetLocation")
            pair, valid = inspect(location.get(GPS_NMEA, ""))
            pairs += pair
            fixes += valid
            raw += valid and bool(location.get(GPS_RAW))
            time.sleep(1)
        print(f"paired_samples={pairs} valid_samples={fixes} also_raw={raw}", flush=True)
        check(pairs >= 2, "no repeatable GGA and RMC samples")
        setup(GPS_RAW)
        check(engine() == "mt", "GPS stopped while RAW still enabled")
    finally:
        setup(0)
        check(engine() == "all", "lock was not restored")
        print(f"restored={initial} engine=all", flush=True)
    print("PASS source switching and delivery")


if __name__ == "__main__":
    main()
