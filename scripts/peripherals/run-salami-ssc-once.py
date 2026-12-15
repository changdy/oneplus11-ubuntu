#!/usr/bin/env python3
"""Opt-in, one-boot timing trial on the installed PHB110. Never boot a device."""

import hashlib
import mmap
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time


ROOT = Path("/var/lib/salami-ssc-once")
DT = Path("/sys/firmware/devicetree/base")
NOTES = "4c3546952b7600e4aa5916a49f773c1f0d777fe22097da469f132b8b4bb78a44"
PAIR = "72d1dc9a052787a73ab272818f5d4bd08ec84e8ea037f718a1080a969ce370d8"
BOOT = "8bfc017f64f4f98782a3b004d151fe4f78ef37579fad7cfd2db30d1b321acd46"


def claim(root):
    # Consume before any device access. A failed attempt must not retry.
    try:
        (root / "armed").rmdir()
    except FileNotFoundError:
        return False
    fd = os.open(root, os.O_DIRECTORY | os.O_RDONLY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)
    return True


def uptime():
    return time.clock_gettime(time.CLOCK_BOOTTIME)


def boot_device():
    # The udev by-partlabel links can arrive after the lookup deadline.
    # Match the kernel partition label and device number. Only read boot_a.
    for part in Path("/sys/class/block").glob("sd*"):
        if "PARTNAME=boot_a" in (part / "uevent").read_text().splitlines():
            dev = Path("/dev") / part.name
            if dev.is_block_device():
                number = dev.stat().st_rdev
                if (part / "dev").read_text().strip() == f"{os.major(number)}:{os.minor(number)}":
                    return dev
    raise RuntimeError("Cannot identify boot_a")


def wait_ready(check, clock, sleep):
    while clock() < 26:
        if check():
            return True
        sleep(0.1)
    return False


def boot_digest(device):
    # The boot partition is larger than the early service memory budget.
    # Avoid charging cold block cache pages to it. Never open for writing.
    fd = os.open(device, os.O_RDONLY | os.O_DIRECT)
    digest = hashlib.sha256()
    try:
        with mmap.mmap(-1, 1024 * 1024) as buf:
            while n := os.readv(fd, [buf]):
                digest.update(buf[:n])
        return digest.hexdigest()
    finally:
        os.close(fd)


def verify_board():
    if ((DT / "model").read_bytes() != b"OnePlus 11 (salami)\0"
            or (DT / "chosen/fdt-handoff/stock-bootargs").read_bytes().rstrip(b"\0")
            != b"oplusboot.prjname=22811"
            or Path("/etc/salami-userdata-build").read_text().strip()
            != "phb110-ubuntu-userdata-20261205T050700Z"
            or hashlib.sha256(Path("/sys/kernel/notes").read_bytes()).hexdigest() != NOTES
            or (DT / "oneplus,salami-voice-pair").read_bytes() != f"{NOTES} {PAIR}\0".encode()):
        raise RuntimeError("Unexpected PHB110 build, kernel or DT")


def main():
    os.umask(0o077)
    if (os.geteuid() or Path(__file__).resolve() != ROOT / "bin/run-salami-ssc-once.py"
            or ROOT.resolve() != ROOT or ROOT.stat().st_uid or ROOT.stat().st_mode & 0o077):
        sys.exit("Requires the dedicated root-owned PHB110 trial directory")
    if not claim(ROOT):
        return
    print(f"Checking board at {uptime():.3f} s", flush=True)
    verify_board()
    if boot_digest(boot_device()) != BOOT:
        sys.exit("Unexpected boot_a")
    print(f"Verified boot_a at {uptime():.3f} s", flush=True)
    if (not wait_ready(Path("/dev/fastrpc-adsp").is_char_device, uptime, time.sleep)
            or Path("/run/salami-als.lock").exists()
            or subprocess.check_output(["findmnt", "-no", "FSTYPE", "-T", "/run"]).strip() != b"tmpfs"):
        sys.exit("Late or competing SSC trial")
    work = Path(tempfile.mkdtemp(prefix="salami-als.", dir="/run"))
    # Use the verified snapshot from the same phone. No device-mapper or
    # stock mounts at boot. Writes are confined to a new copy in tmpfs.
    for folder in ("bin", "live"):
        shutil.copytree(ROOT / folder, work / folder)
    shutil.copyfile(ROOT / "SHA256SUMS", work / "SHA256SUMS")
    # Keep the root-only log and the trial directory in RAM until inspected.
    with (work / "survey.log").open("x") as log:
        print(f"SSC start uptime={uptime():.3f} s", file=log, flush=True)
        result = subprocess.run(["/bin/bash", "bin/run-salami-light.sh", "survey", "10"],
                                cwd=work, env=dict(os.environ, SALAMI_SSC_EARLY="1"),
                                stdout=log, stderr=subprocess.STDOUT)
        print(f"SSC end uptime={uptime():.3f} s result={result.returncode}", file=log)
    return result.returncode


if __name__ == "__main__":
    sys.exit(main())
