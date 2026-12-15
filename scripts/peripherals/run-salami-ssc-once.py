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
RELEASE = "7.3.5-salami-phosh-adsp-rpmh-trial"
MODULE = Path("/lib/modules") / RELEASE / "kernel/drivers/misc/fastrpc.ko"
FASTRPC = "af584873aad0abc516845f621e259d0517c09708ba4e83d047f6488a983862c3"
FW = Path("/lib/firmware/qcom/sm8550/oneplus/salami")
ADSP = "e8087043291a00b847b0eb681c759df7e9965494540e1b1440aff01ced209509"
MODEM = "c5ca97e5506a5d15ee915b4e62abaee0af461371e5064c04f5e47cb5a7ff518c"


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


def boot_edges(device):
    # Include the Android header, the tail containing AVB metadata and size.
    # This is a change check only. The full digest is required at preparation.
    block = 65536
    with device.open("rb", buffering=0) as stream:
        size = stream.seek(0, os.SEEK_END)
        if size < 2 * block:
            raise RuntimeError("Short boot_a")
        stream.seek(0)
        start = stream.read(block)
        stream.seek(size - block)
        end = stream.read(block)
    if len(start) != block or len(end) != block:
        raise RuntimeError("Incomplete boot_a read")
    return hashlib.sha256(size.to_bytes(8, "little") + start + end).hexdigest()


def prepare(root, device):
    if (root / "armed").exists():
        raise RuntimeError("Already armed")
    edges = boot_edges(device)
    if boot_digest(device) != BOOT or edges != boot_edges(device):
        raise RuntimeError("Unexpected or changing boot_a")
    subprocess.run(["sha256sum", "--quiet", "-c", "SHA256SUMS"], cwd=root, check=True)
    with (root / "boot-a.check").open("x") as check:
        check.write(f"{BOOT} {edges}\n")
        check.flush()
        os.fsync(check.fileno())
    print("Verified boot_a and snapshot. Trial remains unarmed.")


def checked_boot(root, device):
    check = root / "boot-a.check"
    if check.is_symlink() or check.read_text() != f"{BOOT} {boot_edges(device)}\n":
        raise RuntimeError("Changed boot_a or missing preflight")


def adsp_running():
    return any((p / "name").read_text().strip() == "adsp"
               and (p / "state").read_text().strip() == "running"
               for p in Path("/sys/class/remoteproc").glob("remoteproc*"))


def ensure_fastrpc():
    # Load the board's exact standalone bridge only on a prepared early
    # boot. No modprobe hooks, dependency loading, unloading or SSR.
    if not adsp_running() or Path("/run/salami-als.lock").exists():
        raise RuntimeError("ADSP unavailable or competing trial")
    state = Path("/sys/module/fastrpc")
    if not state.exists():
        if uptime() >= 26:
            raise RuntimeError("Too late to load FastRPC")
        result = subprocess.run(["/usr/sbin/insmod", MODULE], timeout=4)
        # udev can win the race. Accept that only with a live device node.
        if result.returncode and not state.exists():
            raise RuntimeError("Could not load the FastRPC bridge")
    ready = Path("/dev/fastrpc-adsp").is_char_device
    if not wait_ready(ready, uptime, time.sleep) or not adsp_running():
        raise RuntimeError("No running ADSP and FastRPC pair in the early window")
    print(f"FastRPC ready at {uptime():.3f} s", flush=True)


def verify_board():
    if (os.uname().release != RELEASE
            or (DT / "model").read_bytes() != b"OnePlus 11 (salami)\0"
            or (DT / "chosen/fdt-handoff/stock-bootargs").read_bytes().rstrip(b"\0")
            != b"oplusboot.prjname=22811"
            or Path("/etc/salami-userdata-build").read_text().strip()
            != "phb110-ubuntu-userdata-20261205T050700Z"
            or hashlib.sha256(Path("/sys/kernel/notes").read_bytes()).hexdigest() != NOTES
            or (DT / "oneplus,salami-voice-pair").read_bytes() != f"{NOTES} {PAIR}\0".encode()):
        raise RuntimeError("Unexpected PHB110 build, kernel or DT")
    for path, digest in ((MODULE, FASTRPC), (FW / "adsp.mdt", ADSP), (FW / "modem.mdt", MODEM)):
        if hashlib.sha256(path.read_bytes()).hexdigest() != digest:
            raise RuntimeError("Unexpected PHB110 module or firmware")


def main():
    os.umask(0o077)
    if (os.geteuid() or Path(__file__).resolve() != ROOT / "bin/run-salami-ssc-once.py"
            or ROOT.resolve() != ROOT or ROOT.stat().st_uid or ROOT.stat().st_mode & 0o077):
        sys.exit("Requires the dedicated root-owned PHB110 trial directory")
    if sys.argv[1:] == ["--prepare"]:
        verify_board()
        prepare(ROOT, boot_device())
        return
    if sys.argv[1:]:
        sys.exit("Expected no arguments or --prepare")
    if not claim(ROOT):
        return
    print(f"Checking board at {uptime():.3f} s", flush=True)
    verify_board()
    checked_boot(ROOT, boot_device())
    if subprocess.check_output(["findmnt", "-no", "FSTYPE", "-T", "/run"]).strip() != b"tmpfs":
        sys.exit("Expected /run tmpfs")
    ensure_fastrpc()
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
