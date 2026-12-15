"""Validate PHB110 auxiliary camera RAM logs without opening any camera."""
import re
import sys
from pathlib import Path

from salami_camera_log import AUX as MODE, check, check_capture, check_rx


def report(folder):
    manifest = (folder / "SOURCES.txt").read_text()
    drivers = (folder / "active.txt").read_text()
    log = (folder / "camera.txt").read_text()
    fields = dict(line.split("=", 1) for line in manifest.splitlines() if "=" in line)
    sensors = fields["aux"].split()
    cycles = int(fields.get("aux_cycles", "1"))
    check(1 <= cycles <= 2 and sensors and set(sensors) <= MODE.keys()
          and len(sensors) == len(set(sensors)), "invalid manifest")
    blocks = log.split("profile=")[1:]
    errors = []
    if [b.splitlines()[0] for b in blocks] != sensors * cycles:
        errors.append("incomplete or reordered profiles")
    for i, block in enumerate(blocks):
        n, index = divmod(i, len(sensors))
        name = sensors[index]
        print(f"{name} cycle {n+1}", end=" ")
        try:
            check_capture(name, block)
        except ValueError as error:
            print("FAIL", error)
            errors.append(f"{name} cycle {n+1} {error}")
        if fields.get("aux_cci") == "stream":
            bus = 15 if name == "imx581" else 16
            power = [row for row in block.splitlines() if row.startswith("cci=")]
            print("  " + ", ".join(power))
            if power[:2] != [f"cci={bus} active policy=auto", f"cci={bus} restored=auto"]:
                errors.append(f"{name} cycle {n+1} CCI policy")
            if power[2:] != [f"cci={bus} idle=suspended"]:
                errors.append(f"{name} cycle {n+1} CCI power state")
        try:
            check(n < cycles, "unexpected extra cycle")
            observed = sum(b.startswith(name + "\n") for b in blocks)
            check(n < observed, "missing profile")
            check_rx(name, n, observed, drivers, "aux_cycles" in fields)
        except ValueError as error:
            print("FAIL", error)
            errors.append(f"{name} cycle {n+1} {error}")
    if "camera modules unloaded" not in log:
        errors.append("module teardown")
    if "capture_rc=0" not in log.splitlines():
        errors.append("capture")
    if (folder / "status.txt").read_text().strip() != "finished rc=0":
        errors.append("RAM status")
    for snapshot in ("active.txt", "drivers.txt"):
        kernel = (folder / snapshot).read_text()
        if "SMMU fault messages=0" not in kernel.splitlines() or re.search(
            "unmapped index|Missing ready buf|pipeline stop failed|timed out|timeout|failed to write", kernel, re.I
        ):
            errors.append(f"kernel diagnostics in {snapshot}")
    check(not errors, ", ".join(errors))
    print("PASS auxiliary RAW10 delivery, controls, receiver counts and teardown")


if __name__ == "__main__":
    try:
        report(Path(sys.argv[1]))
    except (ValueError, KeyError, OSError) as error:
        sys.exit(str(error))
