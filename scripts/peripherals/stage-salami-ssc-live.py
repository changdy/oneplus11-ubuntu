#!/usr/bin/env python3
"""Prepare a private FastRPC tree for the PHB110 .831 RAM trial."""

import argparse
from contextlib import contextmanager
import io
import json
import os
from pathlib import Path
import runpy
import shutil
from subprocess import check_output, run
import sys
import tempfile


BIN = Path(__file__).resolve().parent
LP = runpy.run_path(str(BIN / "stock-table.py"))
SUPER = LP["SUPER"]
DIGESTS = {
    "vendor_a": "eede3145b9b93a55cb5fe529a4e907501310fe00f5c72e0a975e85eec4904595",
    "odm_a": "bebacb997b24f4dc2c659f4a782bdfa24278f29114ad6e5b995695445119207c",
}
PERSIST = "/dev/disk/by-partlabel/persist"
DIRECT_LIB = "libsns_direct_channel_skel.so"
DIRECT_SHA = "a3b827743369a2a0f24c155d891f1c26f517e6c721a54a3dbc52e6659d4005dc"


def require_read_only(device):
    if check_output(["blockdev", "--getro", device]).strip() != b"1":
        raise RuntimeError(f"Refusing writable device {device}")


@contextmanager
def mounted(device, dest, fs):
    require_read_only(device)
    dest.mkdir()
    options = "ro,nodev,nosuid,noexec" + (",noload" if fs == "ext4" else "")
    run(["mount", "-t", fs, "-o", options, device, dest], check=True)
    try:
        yield dest
    finally:
        run(["umount", dest], check=True)


@contextmanager
def stock(label):
    expected = DIGESTS[label]
    require_read_only(SUPER)
    with open(SUPER, "rb") as source:
        table = LP["read_stock_table"](source, label)
    name = f"salami-ssc-{os.getpid()}-{label}"
    device = "/dev/mapper/" + name
    run(["dmsetup", "create", name, "--readonly", "--table", table], check=True)
    try:
        if check_output(["sha256sum", device]).decode().split()[0] != expected:
            raise RuntimeError(f"Unexpected PHB110 .831 digest for {label}")
        with mounted(device, Path(label), "erofs") as dest:
            yield dest
    finally:
        run(["dmsetup", "remove", name], check=True)


def copy_registry(source, dest):
    # Work only on a copy. The daemon rewrites calibration and registry groups.
    if source.resolve() != source.absolute() or (source / "registry").is_symlink():
        raise ValueError("Unexpected registry path")
    groups = dest / "registry"
    groups.mkdir(parents=True)
    for item in (source / "registry").iterdir():
        if not item.is_symlink() and item.is_file():
            shutil.copyfile(item, groups / item.name)
    for name in ("sns_reg_version", "sns_reg_config"):
        item = source / name
        if not item.is_symlink() and item.is_file():
            shutil.copyfile(item, dest / name)
    for name in ("sns_cm", "alsps_platform.config", "cct_rear_platform.config"):
        if not (groups / name).is_file():
            raise ValueError(f"Missing PHB110 sensor group {name}")


def stage_platform(dest):
    soc = Path("/sys/devices/soc0")
    debug = Path("/sys/kernel/debug/qcom_socinfo")
    values = [p.read_text().strip() for p in (
        soc / "soc_id", debug / "hardware_platform", debug / "hardware_platform_subtype",
        debug / "platform_version")]
    if values != ["519", "8", "0", "65536"]:
        raise RuntimeError("Unexpected SM8550 platform")
    dest.mkdir()
    for name in ("soc_id", "revision"):
        shutil.copyfile(soc / name, dest / name)
    for key, value in {"hw_platform": "MTP", "platform_subtype": "Unknown",
                       "platform_subtype_id": values[2], "platform_version": values[3]}.items():
        (dest / key).write_text(value + "\n")


def verify_index(sensors):
    index = sensors / "persist/registry/sns_reg_config"
    groups = json.loads(index.read_bytes())["sns_reg_config"]
    # The DSP indexes absolute path and mtime in seconds. Two files can share
    # a basename (qsh_ble.json on .831) without referring to the same sensor.
    files = {}
    for folder, prefix in (("config", "/vendor/etc/sensors/config/"),
                           ("odm-config", "/odm/etc/sensor/config/")):
        for f in (sensors / folder).glob("*.json"):
            files[prefix + f.name] = f.stat().st_mtime_ns // 1_000_000_000
    expected = {k: int(v["data"]) for k, v in groups.items() if k != "owner"}
    if not files or files != expected:
        raise ValueError("Stock sensor registry paths or mtimes differ from the staged tree")
    print(f"Verified {len(files)} registry paths and timestamps")


def self_test():
    try:
        LP["read_stock_table"](io.BytesIO(b""), "odm_a")
    except ValueError:
        pass
    else:
        raise RuntimeError("Accepted an empty super image")
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp).resolve()
        groups = root / "orig/registry"
        groups.mkdir(parents=True)
        for name in ("sns_cm", "alsps_platform.config", "cct_rear_platform.config"):
            (groups / name).write_text("original")
        (groups / "link").symlink_to("sns_cm")
        (groups.parent / "sns_reg_version").write_text("version=7")
        copy_registry(groups.parent, root / "copy")
        (root / "copy/registry/sns_cm").write_text("updated")
        if ((groups / "sns_cm").read_text() != "original"
                or (root / "copy/registry/link").exists()
                or (root / "copy/sns_reg_version").read_text() != "version=7"):
            raise RuntimeError("Registry copy test failed")
    print("Registry isolation test passed")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--self-test", action="store_true")
    parser.add_argument("--direct", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        self_test()
        return
    os.umask(0o077)
    work = Path.cwd()
    if (os.geteuid() or work.parent != Path("/run") or not work.name.startswith("salami-als.")
            or work.stat().st_uid or work.stat().st_mode & 0o077
            or check_output(["findmnt", "-no", "FSTYPE", "-T", work]).strip() != b"tmpfs"
            or b"oneplus,salami" not in Path("/proc/device-tree/compatible").read_bytes().split(b"\0")):
        sys.exit("Use a private root-owned /run/salami-als.* tmpfs directory on Salami")
    base = work / "live"
    base.mkdir()
    stage_platform(base / "socinfo")
    with stock("vendor_a") as vendor, stock("odm_a") as odm:
        run([sys.executable, "-IB", BIN / "stage-salami-ssc-config.py", "--separate-odm",
             vendor / "etc/sensors",
             odm / "etc/sensor/config", base / "sensors"], check=True)
    with mounted(PERSIST, work / "persist", "ext4") as persist:
        copy_registry(persist / "sensors/registry", base / "sensors/persist")
    verify_index(base / "sensors")
    if args.direct:
        with mounted("/dev/disk/by-partlabel/dsp_a", work / "dsp_a", "ext4") as dsp:
            source = dsp / "adsp" / DIRECT_LIB
            if source.resolve() != source or not source.is_file():
                raise ValueError("Unexpected DSP library path")
            target = base / "dsp/adsp" / DIRECT_LIB
            target.parent.mkdir(parents=True)
            shutil.copyfile(source, target)
            if check_output(["sha256sum", target]).decode().split()[0] != DIRECT_SHA:
                raise ValueError("Unexpected PHB110 direct channel library")
    print("Prepared a private copy of the PHB110 sensor registry")


if __name__ == "__main__":
    main()
