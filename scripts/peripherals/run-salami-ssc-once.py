#!/usr/bin/env python3
"""Prepare a PHB110 SSC snapshot. Never enable a service, reboot or attach."""

import hashlib
import mmap
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tarfile


ROOT = Path("/var/lib/salami-ssc-once")
DISPLAY = Path("/var/lib/salami-ssc-display")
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
    if size % 512:
        raise RuntimeError("Unaligned boot_a")
    return f"{size // 512} {hashlib.sha256(start + end).hexdigest()}"


def prepare(root, device, *, boot=None):
    if (root / "armed").exists():
        raise RuntimeError("Already armed")
    edges = boot_edges(device)
    if boot_digest(device) != (BOOT if boot is None else boot) or edges != boot_edges(device):
        raise RuntimeError("Unexpected or changing boot_a")
    subprocess.run(["sha256sum", "--strict", "--quiet", "-c", "SHA256SUMS"], cwd=root, check=True)
    with (root / "boot-a.check").open("x") as check:
        check.write(edges + "\n")
        check.flush()
        os.fsync(check.fileno())
    print("Verified boot_a and snapshot inputs.")


def checked_boot(root, device):
    check = root / "boot-a.check"
    if check.is_symlink() or check.read_text() != boot_edges(device) + "\n":
        raise RuntimeError("Changed boot_a or missing preflight")


def pack(root, board_files, *, inputs=None):
    # Only these files belong in the RAM copy. Do not follow links or package
    # unlisted files from a previous run. The registry uses second-resolution mtimes.
    manifest = root / "SHA256SUMS"
    hashes = {}
    for line in manifest.read_text().splitlines():
        if not re.fullmatch(r"[0-9a-f]{64}  (bin|live)/[A-Za-z0-9_./+-]+", line):
            raise RuntimeError("Unexpected snapshot entry")
        digest, name = line.split("  ")
        if name in hashes or ".." in Path(name).parts or Path(name).as_posix() != name:
            raise RuntimeError("Duplicate or invalid snapshot path")
        hashes[name] = digest
    required = {"bin/salami-ssc-direct", "bin/check-salami-light.py",
                "live/sensors/persist/registry/sns_irq",
                "live/dsp/adsp/libsns_direct_channel_skel.so"}
    if not required <= hashes.keys() or "bin/run-salami-ssc-once.sh" not in hashes:
        raise RuntimeError("Missing early SSC inputs")
    archive = root / "snapshot.tar"
    with tarfile.open(archive, "x", format=tarfile.GNU_FORMAT) as tar:
        for name in sorted(hashes):
            if not (name in required or name.startswith("live/")):
                continue
            source = (inputs or root) / name
            if (source.resolve() != source or not source.is_file() or source.stat().st_nlink != 1
                    or hashlib.sha256(source.read_bytes()).hexdigest() != hashes[name]):
                raise RuntimeError("Unverified input to SSC archive")
            tar.add(source, arcname=name, recursive=False)
        tar.add(manifest, arcname="SHA256SUMS", recursive=False)
    # Recheck all prepared data in one sequential read at boot. Only a
    # verified, root-owned archive is extracted into a new private directory.
    with (root / "early.sha256").open("x") as check:
        for path in (*board_files, root / "bin/run-salami-ssc-once.sh",
                     root / "boot-a.check", manifest, archive):
            # Keep snapshot paths relative so a fully checked staging
            # directory can be renamed into place without rewriting hashes.
            name = path.relative_to(root) if path.is_relative_to(root) else path
            check.write(f"{hashlib.sha256(path.read_bytes()).hexdigest()}  {name}\n")
    subprocess.run(["sha256sum", "--strict", "--quiet", "-c", "early.sha256"], cwd=root, check=True)
    print("Prepared SSC archive. No service enabled.")


def display_snapshot(work, root, device, board_files, *, mobile_boot=None):
    # Keep the unpacked registry on tmpfs. The persistent directory only
    # contains the launcher, preflight checks and one sealed input archive.
    if root.exists() or root.is_symlink():
        raise RuntimeError("Refusing to overwrite an existing SSC setup")
    subprocess.run(["sha256sum", "--strict", "--quiet", "-c", "SHA256SUMS"], cwd=work, check=True)
    subprocess.run([sys.executable, "-IB", "bin/stage-salami-ssc-live.py", "--direct"],
                   cwd=work, check=True)
    with (work / "SHA256SUMS").open("a") as manifest:
        for path in sorted((work / "live").rglob("*")):
            if path.is_file():
                manifest.write(f"{hashlib.sha256(path.read_bytes()).hexdigest()}  {path.relative_to(work)}\n")
    prepare(work, device, boot=mobile_boot)
    root.mkdir(mode=0o700)
    try:
        (root / "bin").mkdir()
        for name in ("bin/run-salami-ssc-once.sh", "SHA256SUMS", "boot-a.check"):
            shutil.copyfile(work / name, root / name)
        if mobile_boot is not None:
            for name in ("bin/boards", "bin/match-phb110-board.sh"):
                shutil.copyfile(work / name, root / name)
                board_files = (*board_files, root / name)
        pack(root, board_files, inputs=work)
        checked_boot(root, device)
    except BaseException:
        shutil.rmtree(root)
        raise


def adsp_running():
    return any((p / "name").read_text().strip() == "adsp"
               and (p / "state").read_text().strip() == "running"
               for p in Path("/sys/class/remoteproc").glob("remoteproc*"))


def verify_board(notes=NOTES, pair=PAIR):
    if (os.uname().release != RELEASE
            or (DT / "model").read_bytes() != b"OnePlus 11 (salami)\0"
            or (DT / "chosen/fdt-handoff/stock-bootargs").read_bytes().rstrip(b"\0")
            != b"oplusboot.prjname=22811"
            or Path("/etc/salami-userdata-build").read_text().strip()
            != "phb110-ubuntu-userdata-20261205T050700Z"
            or hashlib.sha256(Path("/sys/kernel/notes").read_bytes()).hexdigest() != notes
            or (DT / "oneplus,salami-voice-pair").read_bytes() != f"{notes} {pair}\0".encode()):
        raise RuntimeError("Unexpected PHB110 build, kernel or DT")
    for path, digest in ((MODULE, FASTRPC), (FW / "adsp.mdt", ADSP), (FW / "modem.mdt", MODEM)):
        if hashlib.sha256(path.read_bytes()).hexdigest() != digest:
            raise RuntimeError("Unexpected PHB110 module or firmware")


def main():
    os.umask(0o077)
    work = Path(__file__).resolve().parents[1]
    if (os.geteuid() or Path(__file__).resolve() != work / "bin/run-salami-ssc-once.py"
            or work.stat().st_uid or work.stat().st_mode & 0o077):
        sys.exit("Requires the dedicated root-owned PHB110 trial directory")
    display = sys.argv[1:] == ["--prepare-display"]
    if display:
        if (work.parent != Path("/run") or not work.name.startswith("salami-als.")
                or (ROOT / "armed").exists() or DISPLAY.resolve() != DISPLAY):
            sys.exit("Use a fresh /run/salami-als.* directory with no armed trial")
    elif work != ROOT or sys.argv[1:] != ["--prepare"]:
        sys.exit("Explicit --prepare or --prepare-display in the corresponding directory required")
    verify_board()
    if not adsp_running():
        sys.exit("ADSP unavailable during preflight")
    device = boot_device()
    board_files = (Path("/sys/kernel/notes"), DT / "model",
                   DT / "chosen/fdt-handoff/stock-bootargs", DT / "oneplus,salami-voice-pair",
                   Path("/etc/salami-userdata-build"), MODULE, FW / "adsp.mdt", FW / "modem.mdt")
    if display:
        display_snapshot(work, DISPLAY, device, board_files)
    else:
        prepare(ROOT, device)
        pack(ROOT, board_files)
        checked_boot(ROOT, device)
    verify_board()


if __name__ == "__main__":
    sys.exit(main())
