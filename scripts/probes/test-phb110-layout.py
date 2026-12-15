#!/usr/bin/env python3
"""Check normalization and the real early-boot parser using a packaged ARM64 BusyBox."""
from pathlib import Path
import os
import re
import subprocess
import sys
import tempfile

import phb110_qemu as v


def main(archive):
    scripts = Path(__file__).resolve().parents[1]
    cpio = archive.read_bytes()
    good = v.archive_member(cpio, "etc/ufs-layout")
    init = v.archive_member(cpio, "init").decode("ascii")
    start = init.index('[ "$(wc -l < /etc/ufs-layout)"')
    end = init.index(' || diagnostics "REJECT invalid UFS layout"', start)
    guard = init[start:end]
    rows = good.splitlines(keepends=True)
    v.need(len(rows) == 6 and good.endswith(b"\n"), "invalid test fixture")
    cases = {
        "canonical": (good, True, True),
        "missing final LF": (good[:-1], True, False),
        "CRLF": (good.replace(b"\n", b"\r\n"), True, False),
        "incomplete": (b"".join(rows[:5]), False, False),
        "duplicate": (b"".join(rows[:5] + rows[4:5]), False, False),
        "reordered": (b"".join(rows[::-1]), False, False),
        "extra": (good + rows[-1], False, False),
        "blank row": (good + b"\n", False, False),
        "geometry": (re.sub(rb"^0 [0-9]+ ", b"0 8 ", good), False, False),
        "hash": (good[:-2] + b"z\n", False, False),
        "missing field": (good[:-65] + b"\n", False, False),
    }
    with tempfile.TemporaryDirectory() as tmp:
        here = Path(tmp)
        bb = here / "busybox"
        bb.write_bytes(v.archive_member(cpio, "bin/busybox"))
        bb.chmod(0o700)
        env = {**os.environ, "PATH": tmp}
        for applet in ("awk", "wc"):
            (here / applet).symlink_to("busybox")
        source = here / "layout"
        for name, (data, accept, boot) in cases.items():
            source.write_bytes(data)
            built = subprocess.run([sys.executable, scripts / "make-ufs-trial-layout.py",
                                    "--normalize", source], capture_output=True)
            v.need((built.returncode == 0) == accept, "normalizer: " + name)
            v.need(built.stdout == (good if accept else b""), "normalized output: " + name)
            result = subprocess.run([bb, "sh", "-c", guard.replace("/etc/ufs-layout", "./layout")],
                                    env=env, cwd=here)
            v.need((result.returncode == 0) == boot, "BusyBox parser: " + name)
            print(f"PASS {name}: build accepted={accept}, raw boot accepted={boot}")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("Usage (ARM64 or binfmt_misc): test-phb110-layout.py GUARD_CPIO")
    main(Path(sys.argv[1]))
