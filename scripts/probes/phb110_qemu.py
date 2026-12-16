#!/usr/bin/env python3
"""Boot the intact installed kernel payload on six stock-GPT QEMU scratch disks."""

import hashlib
import json
import os
from pathlib import Path
import struct
import subprocess
import sys


HERE = Path(__file__).resolve().parent
BUILD = Path(os.environ.get("PHB110_FIXTURES", HERE.parents[1] / "build")).resolve()
GPT = BUILD / "coordination-20261211/stock-gpt"
EXTRACT = HERE / "extract-phb110-initramfs.py"
BUILD_ID = b"phb110-ubuntu-userdata-20261205T050700Z\n"
BLOCK = 4096
ROOT_START = 4234843 * BLOCK
ROOT_SIZE = 489791553536
LUNS = (4, 2, 0, 5, 1, 3)


def need(condition, message):
    if not condition:
        raise RuntimeError(message)


def run(*command, **kwargs):
    return subprocess.run(command, check=True, **kwargs)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def checked_ram_kernel(trial):
    """QEMU boots the bare Image. Check it against the Android v4 RAM package."""
    image = trial / "Image-rpmh-ram"
    dtb = trial / "salami.dtb"
    with (trial / "boot-rpmh-ram.img").open("rb") as boot:
        header = boot.read(4096)
        need(len(header) == 4096 and header[:8] == b"ANDROID!" and
             struct.unpack_from("<I", header, 40)[0] == 4, "expected Android v4 boot image")
        size, ramdisk = struct.unpack_from("<II", header, 8)
        need(ramdisk == 0 and size == image.stat().st_size + dtb.stat().st_size and
             boot.read(size) == image.read_bytes() + dtb.read_bytes(), "Android boot payload mismatch")
    return image


def extract_image(image, scratch, label):
    kernel = scratch / f"{label}.Image"
    cpio = scratch / f"{label}.cpio"
    kernel.write_bytes(image)
    run(sys.executable, EXTRACT, kernel, cpio)
    return kernel, cpio.read_bytes()


def archive_member(cpio, path):
    member = run("cpio", "-i", "--quiet", "--to-stdout", path, input=cpio, capture_output=True).stdout
    need(member, f"embedded initramfs lacks {path}")
    return member


def partition_table(primary):
    array_lba, quantity, entry_size = struct.unpack_from("<QII", primary, BLOCK + 72)
    offset = array_lba * BLOCK
    need(primary[BLOCK:BLOCK + 8] == b"EFI PART" and entry_size >= 128
         and offset + quantity * entry_size <= len(primary), "unsupported stock GPT table")
    parts = {}
    for index in range(quantity):
        entry = primary[offset + index * entry_size:offset + (index + 1) * entry_size]
        if entry[:16] != bytes(16):
            first, last = struct.unpack_from("<QQ", entry, 32)
            name = entry[56:128].decode("utf-16-le").split("\0", 1)[0]
            parts[index + 1] = (name, first * BLOCK, (last + 1 - first) * BLOCK)
    return parts


def make_disk(path, size, primary, backup_offset, backup, root_fs=None):
    with path.open("xb") as file:
        file.truncate(size)
        file.write(primary)
        file.seek(backup_offset)
        file.write(backup)
    if root_fs is not None:
        run("dd", f"if={root_fs}", f"of={path}", f"bs={BLOCK}", f"seek={ROOT_START // BLOCK}",
            "conv=notrunc,sparse", "status=none")
    path.chmod(0o400)
    return path


def prepare_disks(scratch, layout, root_fs, wrong_fs, evidence):
    normal, alternatives, protected = {}, {}, set()
    rows = [line.split() for line in layout.decode("ascii").splitlines()]
    need(len(rows) == 6, "expected six embedded UFS layout rows")
    for lun, row in enumerate(rows):
        number, sectors, primary_blocks, backup_lba, backup_blocks, primary_sha, backup_sha, _, _ = row
        need(int(number) == lun, "unexpected embedded UFS layout order")
        size, backup_offset = int(sectors) * 512, int(backup_lba) * BLOCK
        primary = (GPT / f"lun{lun}-primary.bin").read_bytes()
        backup = (GPT / f"lun{lun}-backup.bin").read_bytes()
        need(len(primary) == int(primary_blocks) * BLOCK and digest(primary) == primary_sha
             and len(backup) == int(backup_blocks) * BLOCK and digest(backup) == backup_sha
             and backup_offset + len(backup) <= size, f"stock GPT verification failed for LUN {lun}")
        parts = partition_table(primary)
        evidence.write(f"LUN {lun} bytes={size} primary={primary_sha} backup={backup_sha} partitions={len(parts)}\n")
        protected.update((str(lun), str(part)) for part in parts if (lun, part) != (0, 14))
        if lun == 0:
            need(parts[14] == ("userdata", ROOT_START, ROOT_SIZE), "archived userdata identity changed")
            alternatives["wrong-root"] = (lun, make_disk(scratch / "wrong-root.raw", size, primary,
                                                         backup_offset, backup, wrong_fs))
        else:
            protected.add((str(lun), "disk"))
        if lun == 5:
            mismatch = backup[:-1] + bytes([backup[-1] ^ 1])
            alternatives["wrong-gpt"] = (lun, make_disk(scratch / "wrong-gpt.raw", size, primary,
                                                        backup_offset, mismatch))
        normal[lun] = make_disk(scratch / f"lun{lun}.raw", size, primary, backup_offset, backup,
                                root_fs if lun == 0 else None)
    return normal, alternatives, protected


def overlays(scratch, case, disks):
    files = {}
    for lun in LUNS:
        overlay = scratch / f"{case}-lun{lun}.qcow2"
        run("qemu-img", "create", "-q", "-f", "qcow2", "-F", "raw", "-b", disks[lun],
            "-o", f"cluster_size={BLOCK}", overlay)
        files[lun] = overlay
    return files


def disk_args(disks):
    args = []
    for lun, disk in disks.items():
        args += ["-drive", f"if=none,id=lun{lun},format=qcow2,file={disk}", "-device",
                 f"virtio-blk-device,drive=lun{lun},serial=salami-qemu-lun{lun},"
                 f"logical_block_size={BLOCK},physical_block_size={BLOCK}"]
    return args


def boot(kernel, disks, out, case, timeout, *, dtb=None, machine="virt", cpus=2):
    command = ["qemu-system-aarch64", "-machine", machine, "-cpu", "cortex-a72", "-smp", str(cpus), "-m", "1024",
               "-nodefaults", "-nic", "none", "-display", "none", "-monitor", "none", "-serial", "stdio",
               "-no-reboot", "-kernel", str(kernel)]
    if dtb is not None:
        command += ["-dtb", str(dtb)]
    command += disk_args(disks)
    (out / f"{case}.command.json").write_text(json.dumps(command, indent=2) + "\n")
    log = out / f"{case}.log"
    with log.open("wb") as serial:
        run(*command, stdout=serial, stderr=subprocess.STDOUT, timeout=timeout)
    result = log.read_text(errors="replace")
    need("reboot: Power down" in result and "Kernel panic" not in result and "UFS-QEMU FAIL" not in result,
         f"{case} did not cleanly power off, see {log.name}")
    return result


def verify_maps(disks, out, case, *, positive):
    mapped = {}
    for lun, disk in disks.items():
        raw = run("qemu-img", "map", "--output=json", disk, capture_output=True, text=True).stdout
        mapped[lun] = [extent for extent in json.loads(raw) if extent["depth"] == 0 and extent["present"]]
    (out / f"{case}.overlay-writes.json").write_text(json.dumps(mapped, indent=2) + "\n")
    for lun, extents in mapped.items():
        if positive and lun == 0:
            need(extents and all(ROOT_START <= ext["start"] and
                                 ext["start"] + ext["length"] <= ROOT_START + ROOT_SIZE for ext in extents),
                 f"{case} missing userdata writes or wrote outside userdata")
        else:
            need(not extents, f"{case} wrote to LUN {lun}")
