#!/usr/bin/env python3
"""Report ARM64 boot and KVM API evidence without creating a VM."""

import fcntl
import gzip
import os
from pathlib import Path
import platform
import stat
import subprocess
import sys


def main():
    print(f"Kernel: {platform.release()} {platform.machine()}")
    tree = Path("/sys/firmware/devicetree/base")
    for name in ("model", "compatible"):
        path = tree / name
        if path.is_file():
            values = path.read_bytes().rstrip(b"\0").split(b"\0")
            print(f"{name}: {', '.join(value.decode(errors='replace') for value in values)}")

    config = Path("/proc/config.gz")
    if config.is_file():
        with gzip.open(config, "rt") as lines:
            for line in lines:
                setting = line.rstrip()
                if setting.startswith(("CONFIG_VIRTUALIZATION=", "CONFIG_KVM=")):
                    print(setting)
                elif setting == "# CONFIG_KVM is not set":
                    print(setting)
    else:
        print(f"Kernel config unavailable: {config}")

    log_pattern = r"All CPU.*started at EL|kvm(\s|:)|Gunyah"
    try:
        log = subprocess.run(
            ["journalctl", "-k", "-b", "-q", "--no-pager", "-o", "cat", f"--grep={log_pattern}"],
            capture_output=True,
            text=True,
            timeout=5,
        )
        print(log.stdout.rstrip() or "No matching boot messages visible to this user.")
    except (OSError, subprocess.TimeoutExpired) as error:
        print(f"Boot journal unavailable: {error}")

    device = "/dev/kvm"
    try:
        mode = os.stat(device).st_mode
        if not stat.S_ISCHR(mode):
            print(f"{device}: expected a character device", file=sys.stderr)
            return 1
        print(f"{device}: character device ({stat.filemode(mode)})")
        fd = os.open(device, os.O_RDWR | os.O_CLOEXEC)
        try:
            # _IO(KVMIO, 0x00) in the Linux ARM64 KVM UAPI.
            version = fcntl.ioctl(fd, 0xAE00)
        finally:
            os.close(fd)
    except OSError as error:
        print(f"{device}: {error.strerror}", file=sys.stderr)
        return 1

    print(f"KVM_GET_API_VERSION: {version}")
    return 0 if version == 12 else 1


if __name__ == "__main__":
    sys.exit(main())
