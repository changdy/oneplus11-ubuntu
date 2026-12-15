#!/usr/bin/env python3
"""Verify a PHB110 single-boot rule against real binaries without opening a device."""

import argparse
from hashlib import sha256
from pathlib import Path
import runpy
import subprocess
from tempfile import TemporaryDirectory

generator = runpy.run_path(str(Path(__file__).resolve().parents[1] / "prepare-salami-iris-boot.py"))
render = generator["render"]
rule = generator["RULE_PATH"]
helper = generator["HELPER_PATH"]

# Preserve the inspected Iris stage for the original and rechecked root templates.
expected = {
    "4bc4ffcfc6d9abd3b9055b106fcd9765344a96fc386882a39767a84476794b60":
        "381d848a4754f7e7236b8bc892818f8d18806336fca01295c2d9e2910e799714",
    "b60e95cfe045936e6b35e0b7d33f1aa43f74da72b56b03078ff5f33ea9eb4f85":
        "c332dcfa94cd714c98cc762787df7885b9ca9333ca551f5db32029ff503f2da2",
    "15de26bb1c0a1b28a1d03b24edf71cbb32ce6695754ebcc2e3dea315ea70c7c8":
        "76b2078a37235a28c6160b50dccb9a1deeb100967ff9fb488dfbfce9bb18aee0",
}


def reject(root, module, handoff, label):
    try:
        render(root, module, handoff)
    except ValueError:
        print("PASS rejected", label)
        return
    raise RuntimeError(f"accepted {label}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    parser.add_argument("module", type=Path)
    parser.add_argument("handoff", type=Path)
    parser.add_argument("--filter-cameras", action="store_true")
    parser.add_argument("--filter-greeter", action="store_true")
    args = parser.parse_args()
    module, handoff = args.module.read_bytes(), args.handoff.read_bytes()
    data = render(args.root, module, handoff)
    if sha256(data).hexdigest() != expected[sha256(handoff).hexdigest()]:
        raise RuntimeError("generated handoff differs from boot fixture")
    subprocess.run(["sh", "-n"], input=data, check=True)
    print("PASS exact handoff and shell syntax", sha256(data).hexdigest())
    # Only the two Iris events may skip the original import. Keep the
    # distribution's handling of every other event intact, including remove.
    rules = data.split(b"<<'END_SALAMI_V4L'\n")[1].split(b"END_SALAMI_V4L\n")[0]
    branch = generator["MATCH"]
    fallback = generator["IMPORT"]
    inserted = branch + fallback + generator["LABEL"]
    if (not branch.startswith(b'ACTION=="add|change", ') or
            b'ENV{SALAMI_IRIS_IDENTIFIED}="$env{ACTION}"' not in branch or
            rules.count(inserted) != 1 or
            rules.replace(inserted, fallback) != (args.root / rule).read_bytes()):
        raise RuntimeError("unexpected event coverage or vendor fallback")
    print("PASS add/change marker and exact vendor fallback")
    if args.filter_cameras or args.filter_greeter:
        marker = b"if salami_stage; then\n"
        extra = generator["camera_filter"](args.root)
        armed = render(args.root, module, handoff, filter_cameras=True)
        if data.count(marker) != 1 or data.replace(marker, marker + extra) != armed:
            raise RuntimeError("camera filter outside the successful udev stage")
        subprocess.run(["sh", "-n"], input=armed, check=True)
        print("PASS WirePlumber filter under udev success branch", sha256(armed).hexdigest())
        if args.filter_greeter:
            greeter = render(args.root, module, handoff, filter_greeter=True)
            subprocess.run(["sh", "-n"], input=greeter, check=True)
            unit = greeter.split(b"<<'END_SALAMI_GST'\n")[1].split(b"END_SALAMI_GST\n")[0]
            if (b"service=/run/systemd/system/user@100.service.d\n" not in greeter or
                    b"user@.service.d" in greeter or
                    b"libgstvideo4linux2.so) continue ;;" not in greeter or
                    b"GST_REGISTRY_1_0=/run/user/100/" not in unit or
                    sha256(unit).hexdigest().encode() not in greeter):
                raise RuntimeError("unexpected GStreamer filter scope")
            print("PASS isolated greeter plugin view and registry", sha256(greeter).hexdigest())
        with TemporaryDirectory() as directory:
            fixture = Path(directory)
            for path in generator["WP_FILES"]:
                (fixture / path).parent.mkdir(parents=True, exist_ok=True)
                (fixture / path).write_bytes((args.root / path).read_bytes())
            for path in generator["WP_FILES"]:
                target = fixture / path
                original = target.read_bytes()
                target.write_bytes(original + b"x")
                try:
                    generator["camera_filter"](fixture)
                except ValueError:
                    print("PASS rejected changed", path)
                else:
                    raise RuntimeError(f"accepted changed {path}")
                target.write_bytes(original)
    reject(args.root, module + b"x", handoff, "unknown module")
    reject(args.root, module, handoff + b"x", "unknown handoff")
    reject(args.root, module, data, "duplicate override")
    with TemporaryDirectory() as tmp:
        root = Path(tmp)
        for path in (rule, helper):
            (root / path).parent.mkdir(parents=True, exist_ok=True)
            (root / path).write_bytes((args.root / path).read_bytes())
        for path in (rule, helper):
            original = (root / path).read_bytes()
            (root / path).write_bytes(original + b"x")
            reject(root, module, handoff, f"changed {path}")
            (root / path).write_bytes(original)
        output = root / "handoff"
        output.write_bytes(b"old")
        command = ["python3", generator["__file__"], root, args.module, args.handoff, output]
        result = subprocess.run(command, capture_output=True)
        if result.returncode == 0 or output.read_bytes() != b"old":
            raise RuntimeError("overwrote an existing script")
        print("PASS preserved existing output")


if __name__ == "__main__":
    main()
