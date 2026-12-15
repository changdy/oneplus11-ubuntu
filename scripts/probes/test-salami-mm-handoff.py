#!/usr/bin/env python3
"""Validate one verified Iris v3 package, D module pair and mm-boot config."""
import argparse
from pathlib import Path
import runpy
import shutil
import subprocess
import tempfile

SCRIPTS = Path(__file__).resolve().parents[1]
GEN = runpy.run_path(str(SCRIPTS / "prepare-salami-mm-boot.py"))


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def verify(package, drivers, config):
    render = GEN["render"]
    script = render(package, drivers, config)
    subprocess.run(["sh", "-n"], input=script, check=True)
    require(script.index(b"ro,noload") < script.index(b"\nuserdata_ready ||")
            < script.index(b"mm_originals && mm_prepare") < script.index(b"\nenable_userdata\n")
            < script.index(b"rw,errors=remount-ro") < script.index(b"if ! userdata_ready;")
            < script.index(b"if mm_originals &&") < script.index(b"mount --move"),
            "invalid handoff order")
    require(script.count(b"ExecStart=/bin/sh") == 1 and b"install-userdata" not in script.split(
        b"mm_originals && mm_prepare")[1], "unexpected execution path")
    stage = script.split(b"<<'SALAMI_MM_STAGE' || return 1\n")[1].split(b"\nSALAMI_MM_STAGE\n")[0] + b"\n"
    identify = stage.split(b"<<'SALAMI_MM_IDENTIFY'\n")[1].split(b"\nSALAMI_MM_IDENTIFY\n")[0] + b"\n"
    for data in (stage, identify):
        subprocess.run(["sh", "-n"], input=data, check=True)
    require(GEN["sha"](stage).encode() in script, "stage hash")
    original = (package / GEN["BASE"] / "identify").read_bytes()
    require(identify != original and identify.replace(
        b"f0c1abadf105880c86b6f8813c4bc38fd5aefa31",
        b"43fa93b6dabc318ebbe6bd7aedb79b1548ed4072") == original, "udev guard changed")
    for name in ("IRIS", "MSM", "CMDLINE"):
        require(GEN[name].encode() in stage, name)
    for name in ("STOCK_IRIS", "STOCK_NOTES"):
        require(GEN[name].encode() not in stage, name)
    print("PASS handoff order, shell syntax, stage hash, driver and udev checks", GEN["sha"](script))

    def reject(path, change):
        original = path.read_bytes()
        try:
            path.write_bytes(change(original))
            try:
                render(package, drivers, config)
            except ValueError:
                print("PASS rejected changed", path.name)
            else:
                raise ValueError(f"accepted altered {path}")
        finally:
            path.write_bytes(original)

    for name in ("msm.ko", "qcom-iris.ko"):
        reject(drivers / name, lambda data: data[:-1])
    for name in ("SHA256SUMS", GEN["BASE"] + "/stage", GEN["BASE"] + "/identify"):
        reject(package / name, lambda data: data + b"#")
    for key in (b"CONFIG_INITRAMFS_FORCE=y", b"CONFIG_CMDLINE_FORCE=y", b"salami_mm_boot_floor=1"):
        reject(config, lambda data: data.replace(key, key[:-1] + b"0"))
    require(script == render(package, drivers, config), "non-reproducible output")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ("iris_v3", "modules", "kernel_config"):
        parser.add_argument(arg, type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as tmp:
        base = Path(tmp)
        pkg = shutil.copytree(args.iris_v3, base / "v3")
        mod = base / "modules"
        mod.mkdir()
        for name in ("msm.ko", "qcom-iris.ko"):
            shutil.copyfile(args.modules / name, mod / name)
        verify(pkg, mod, shutil.copyfile(args.kernel_config, base / "kernel.config"))
