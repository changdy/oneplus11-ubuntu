#!/usr/bin/env python3
"""Inspect the PHB110 NCM gadget. Use --recover over Wi-Fi for a failed HS link.

No persistent changes. A successful fallback lasts until reboot or gadget removal.
Never use while another process is changing USB roles or the gadget configuration.
"""
import argparse
import hashlib
import os
from pathlib import Path
import signal
import time


CONTROLLER = "a600000.usb"
GADGET = Path("kernel/config/usb_gadget/salami")
NOTES = "27ffc4426d6d835b1b5eefed88942f827b15e3239f1eb6652fc42dd916d14395"


def recover(sysfs, apply=False):
    gadget = sysfs / GADGET
    udc = sysfs / "class/udc" / CONTROLLER
    speed = gadget / "max_speed"
    binding = gadget / "UDC"

    def read(path):
        return path.read_text().strip()

    def state():
        return (read(udc / "state"), read(udc / "current_speed"),
                read(sysfs / "class/net/usb0/carrier"))

    def check():
        if (hashlib.sha256((sysfs / "kernel/notes").read_bytes()).hexdigest() != NOTES
                or b"oneplus,salami" not in
                (sysfs / "firmware/devicetree/base/compatible").read_bytes().split(b"\0")
                or read(sysfs / "class/usb_role/a600000.usb-role-switch/role") != "device"
                or read(sysfs / "class/power_supply/qcom-battmgr-usb/online") != "1"
                or read(binding) != CONTROLLER
                or read(gadget / "idVendor") != "0x1d6b"
                or read(gadget / "idProduct") != "0x0104"
                or sorted(p.name for p in (gadget / "functions").iterdir()) != ["ncm.usb0"]
                or read(gadget / "functions/ncm.usb0/ifname") != "usb0"
                or not (gadget / "configs/c.1/ncm.usb0").samefile(gadget / "functions/ncm.usb0")):
            raise RuntimeError("Unexpected board, kernel, USB role or NCM configuration")

    check()
    original = read(speed)
    before = state()
    print("USB", *before, "limit", original, flush=True)
    if not apply or (before[0] == "configured" and before[2] == "1"):
        return
    if original != "super-speed-plus" or before != ("default", "high-speed", "0"):
        raise RuntimeError("Only a stalled high-speed enumeration is eligible")
    for _ in range(5):
        time.sleep(1)
        if state() != before:
            raise RuntimeError("USB state changed, leaving the link alone")
    check()
    if read(speed) != original:
        raise RuntimeError("Speed limit changed, leaving the link alone")

    def bind(limit):
        binding.write_text("\n")
        try:
            time.sleep(1)
            speed.write_text(limit + "\n")
        finally:
            if not read(binding):
                binding.write_text(CONTROLLER + "\n")

    try:
        bind("full-speed")
        for _ in range(30):
            time.sleep(0.5)
            if state() == ("configured", "full-speed", "1"):
                check()
                print("NCM carrier restored at 12 Mbps until reboot")
                return
        raise RuntimeError("Full-speed NCM did not acquire carrier")
    except BaseException:
        if read(binding) == CONTROLLER and read(speed) != original:
            bind(original)
        elif not read(binding):
            speed.write_text(original + "\n")
            binding.write_text(CONTROLLER + "\n")
        print("After rollback", read(binding), read(speed), flush=True)
        raise


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--recover", action="store_true", help="temporarily try full-speed NCM")
    args = parser.parse_args()
    if os.geteuid():
        parser.error("run on the phone as root to inspect USB configfs")
    if args.recover:
        signal.signal(signal.SIGHUP, signal.SIG_IGN)
    recover(Path("/sys"), args.recover)
