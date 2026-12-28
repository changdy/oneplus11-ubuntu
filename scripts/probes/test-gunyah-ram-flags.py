#!/usr/bin/env python3
"""Check the archived Salami report branch offline, without running any device setup."""
from pathlib import Path
import subprocess
import sys
import tempfile


def main(folder):
    def member(name):
        with (folder / "ram.cpio").open("rb") as stream:
            return subprocess.check_output(["cpio", "--quiet", "-i", "--to-stdout", name], stdin=stream)

    script = member("init").decode()
    assert script == Path(__file__).with_name("gunyah-ram-init.sh").read_text()
    # Run only board detection and flag parsing, never PID 1, mounts, USB or reboot.
    logic = script[script.index("compatible()"):script.index("notes=$(sha256sum")]
    prelude = "set -eu\ndt=./mock-tree\n"
    for cmd in ("tr", "grep", "od", "cut"):
        prelude += f'{cmd}() {{ qemu-aarch64-static ./busybox {cmd} "$@"; }}\n'
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        bb = root / "busybox"
        bb.write_bytes(member("bin/busybox"))
        bb.chmod(0o700)
        chosen = root / "mock-tree/chosen"
        chosen.mkdir(parents=True)
        compat = chosen.parent / "compatible"
        compat.write_bytes(b"oneplus,salami\0qcom,sm8550\0")
        prop = chosen / "oneplus,stock-gh-presence"
        mark = chosen / "linux,fdt-handoff"

        def check(expected):
            result = subprocess.run(["qemu-aarch64-static", "./busybox", "sh", "-c",
                                     prelude + logic + 'echo "$board $flags"'],
                                    cwd=root, capture_output=True, text=True)
            assert result.returncode == 0 and result.stdout.strip() == expected, result

        prop.write_bytes((5).to_bytes(4, "big"))
        check("salami unknown")
        mark.touch()
        for n in range(8):
            prop.write_bytes(n.to_bytes(4, "big"))
            check(f"salami {n}")
        for malformed in (b"", b"\x05", b"\0\0\0\x08", b"\x05\0\0\0", b"\0\0\0\x05\0"):
            prop.write_bytes(malformed)
            check("salami unknown")
        prop.unlink()
        check("salami unknown")
        compat.write_bytes(b"linux,dummy-virt\0")
        check("qemu unknown")
        print("PASS 16 simulated board and flag cases with archived ARM64 BusyBox")


if __name__ == "__main__":
    if not __debug__ or len(sys.argv) != 2:
        sys.exit("Usage: test-gunyah-ram-flags.py BUILD_DIR (without -O)")
    main(Path(sys.argv[1]))

