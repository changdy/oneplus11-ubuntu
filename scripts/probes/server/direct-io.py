"""Use page-aligned buffers for O_DIRECT on the QEMU guest or a fresh RAM device."""
import errno
import hashlib
import mmap
import os
from pathlib import Path
import re
import stat
import subprocess
import sys
import tempfile
import time


def transfer(path, expected, extra_flags=0):
    size = 64 * 1024
    fd = os.open(path, os.O_RDWR | os.O_DIRECT | extra_flags)
    try:
        with mmap.mmap(-1, size) as buf:
            start = time.monotonic()
            for offset in range(0, len(expected), size):
                buf[:] = expected[offset:offset + size]
                if os.pwritev(fd, [buf], offset) != size:
                    raise RuntimeError("short write")
            os.fsync(fd)
            written = time.monotonic()
            digest = hashlib.sha256()
            for offset in range(0, len(expected), size):
                if os.preadv(fd, [buf], offset) != size:
                    raise RuntimeError("short read")
                digest.update(buf)
            end = time.monotonic()
            print(f"4 MiB direct write {written-start:.2f}s read {end-written:.2f}s")
            if digest.digest() != hashlib.sha256(expected).digest():
                raise RuntimeError("direct I/O contents differ")
            return written - start, end - written
    finally:
        os.close(fd)


def release_zram(index):
    # The direct write can trigger another udev probe. Wait for the short
    # exclusive-open conflict, but fail on other errors or a persistent user.
    device = Path(f"/sys/block/zram{index}")
    for path, value in ((device / "reset", "1"), (Path("/sys/class/zram-control/hot_remove"), str(index))):
        subprocess.run(["udevadm", "settle", "--timeout=15"], check=True)
        deadline = time.monotonic() + 5
        while True:
            if f"/dev/zram{index} " in Path("/proc/swaps").read_text():
                raise RuntimeError("test device became active swap")
            try:
                path.write_text(value + "\n")
                break
            except OSError as exc:
                if exc.errno != errno.EBUSY or time.monotonic() >= deadline:
                    raise
                time.sleep(0.2)
    if device.exists():
        raise RuntimeError("temporary ZRAM device still present")
    print("temporary ZRAM device removed")


def test_data():
    return b"".join(i.to_bytes(4, "little") * 128 + bytes(range(256)) * 14 for i in range(1024))


def ram_limits():
    # Never take a device path or index from the caller in RAM mode.
    split = Path("/run/salami-server-trial/boot-id")
    if split.exists():
        pair = Path("/run/salami-usb-voice/active").read_text().split()
        if (not re.fullmatch(r"split1-server-[a-f0-9]{16}", split.read_text().strip()) or
                os.uname().release != "7.3.5-salami-phosh-adsp-rpmh-trial" or len(pair) != 2 or
                pair[0] != hashlib.sha256(Path("/sys/kernel/notes").read_bytes()).hexdigest()):
            raise RuntimeError("wrong split1 server kernel")
    elif (not Path("/run/salami-userdata-trial/boot-id").read_text().startswith("server-rpmh-ram-")
          or not os.uname().release.endswith("-server")):
        raise RuntimeError("expected a temporary server boot")
    name = Path("/proc/self/cgroup").read_text().strip().removeprefix("0::")
    if not re.fullmatch(r"/system\.slice/run-[\w.-]+\.service", name):
        raise RuntimeError("expected a private systemd service")
    group = Path("/sys/fs/cgroup" + name)
    if (group / "cgroup.procs").read_text().split() != [str(os.getpid())]:
        raise RuntimeError("shared cgroup")
    index = int(Path("/sys/class/zram-control/hot_add").read_text())
    if index <= 0:
        raise RuntimeError("expected a second ZRAM device")
    try:
        disk = Path(f"/sys/block/zram{index}")
        node = Path(f"/dev/zram{index}")
        (disk / "disksize").write_text("8M\n")
        subprocess.run(["udevadm", "settle", "--timeout=10"], check=True)
        meta = node.lstat()
        dev = (disk / "dev").read_text().strip()
        if not stat.S_ISBLK(meta.st_mode) or dev != f"{os.major(meta.st_rdev)}:{os.minor(meta.st_rdev)}":
            raise RuntimeError("ZRAM identity mismatch")
        if str(node) in Path("/proc/swaps").read_text().split():
            raise RuntimeError("refusing active swap")
        limit = f"{dev} rbps=1048576 wbps=1048576"
        (group / "io.max").write_text(limit + "\n")
        if limit not in (group / "io.max").read_text():
            raise RuntimeError("bandwidth limit missing")
        print("temporary ZRAM io.max", limit, flush=True)
        times = transfer(node, test_data(), os.O_NOFOLLOW | os.O_EXCL)
        original, used = map(int, (disk / "mm_stat").read_text().split()[:2])
        if original != 4194304 or not 0 < used < original:
            raise RuntimeError("ZRAM compression check failed")
        print(f"compressed {original} to {used} bytes")
        if min(times) < 3:
            raise RuntimeError("1 MiB/s limit not enforced in both directions")
    finally:
        release_zram(index)


if sys.argv[1:] == ["ram"]:
    ram_limits()
    sys.exit(0)
if Path("/sys/class/block/vda/serial").read_text().strip() != "salami-server-test":
    raise SystemExit("requires the server QEMU fixture")
if sys.argv[1] == "io":
    with tempfile.NamedTemporaryFile(dir="/var/tmp") as target:
        times = transfer(target.name, os.urandom(4 * 1024 * 1024))
        if min(times) < 3:
            raise SystemExit("1 MiB/s limit not enforced in both directions")
elif sys.argv[1] in ("zram", "release-zram"):
    index = int(sys.argv[2])
    if index <= 0 or f"/dev/zram{index} " in Path("/proc/swaps").read_text():
        raise SystemExit("refusing the system swap device")
    if sys.argv[1] == "release-zram":
        release_zram(index)
    else:
        transfer(f"/dev/zram{index}", test_data())
else:
    raise SystemExit("expected io, zram or release-zram")
