#!/usr/bin/env python3
"""Build the RAM-only MM handoff for the audited 7.3.5 pair and installed Iris v3."""
import argparse
import hashlib
import subprocess
from pathlib import Path

HERE = Path(__file__).resolve().parent / "initramfs"
V3 = "3ce37a362c07898ec50892b4ba9714434ffd220997a10e671a09cd50da908a04"
BASE = "usr/local/lib/salami-iris-boot"
DRIVERS = "/usr/lib/modules/7.3.5-salami-phosh-adsp-rpmh-trial/kernel/drivers"
MSM = "b884aed856e19f255cf84676617abeac930af405a46fbefabe538ec09e05b513"
IRIS = "1a3ad23d3f0d7970b74ac41515b7bc014b1dfa8614d7b407c6546a3b582fc7f9"
STOCK_IRIS = "74696e0d25f17466517da183bd96b29c14a9ce78480843b8b7d4462647693116"
STOCK_NOTES = "07fb51531d69b648977993ff4773580f2023714751915d3470815920404f65d3"
CMDLINE = "d06dfce1fa8302a217a5e32dca2c1bcfe0f22ea0a5c6e6cdb7944bbee8b35d16"


def sha(data):
    return hashlib.sha256(data).hexdigest()


def verified(path, expected):
    data = path.read_bytes()
    if path.is_symlink() or sha(data) != expected:
        raise ValueError(f"unrecognized MM input {path}")
    return data


def once(text, old, new):
    if text.count(old) != 1:
        raise ValueError(f"missing or ambiguous anchor {old}")
    return text.replace(old, new)


def render(package, modules, config, *, stock=None):
    return render_pair(package, modules, config, MSM, stock=stock)


def render_pair(package, modules, config, msm_digest, *, stock=None):
    for name, digest in (("msm.ko", msm_digest), ("qcom-iris.ko", IRIS)):
        verified(modules / name, digest)
    lines = config.read_text().splitlines()
    command, = [s for s in lines if s.startswith("CONFIG_CMDLINE=")]
    if (not {"CONFIG_INITRAMFS_FORCE=y", "CONFIG_CMDLINE_FORCE=y"} <= set(lines)
            or sha((command.split('"')[1] + "\n").encode()) != CMDLINE):
        raise ValueError("requires the paired MM and UFS kernel configuration")

    receipt = verified(package / "SHA256SUMS", V3)
    inputs = {line[66:]: line[:64] for line in receipt.decode("ascii").splitlines()}
    files = {name: verified(package / name, digest) for name, digest in inputs.items()}
    inputs[BASE + "/SHA256SUMS"] = V3
    checks = " &&\n        ".join(f'mm_check "/newroot/{name}" {digest}'
                                   for name, digest in inputs.items())

    # This stage lives inside the kernel it identifies. Pinning its own final
    # ELF notes here would be circular. Check the forced command line and both
    # drivers, and check final ELF notes independently against the packaged image.
    stage = files[BASE + "/stage"].decode("ascii")
    msm_path = DRIVERS + "/gpu/drm/msm/msm.ko"
    stage = once(stage, STOCK_IRIS, IRIS)
    stage = once(stage, "for input in /sys/kernel/notes ",
                 f"for input in /proc/cmdline {msm_path} ")
    stage = once(stage, STOCK_NOTES + "  /sys/kernel/notes",
                 f"{CMDLINE}  /proc/cmdline\n{msm_digest}  {msm_path}")
    # udev checks the loaded module's GNU note independently of the file.
    # Keep every device, boot ID and vendor check from the verified helper.
    identify = once(files[BASE + "/identify"].decode("ascii"),
                    "43fa93b6dabc318ebbe6bd7aedb79b1548ed4072",
                    "f0c1abadf105880c86b6f8813c4bc38fd5aefa31")
    stage = once(stage, 'install -m 0755 "$base/identify" "$view/identify"',
                 'cat > "$view/identify" <<\'SALAMI_MM_IDENTIFY\'\n' + identify
                 + 'SALAMI_MM_IDENTIFY\nchmod 0755 "$view/identify"')
    template = (HERE / "salami-mm-handoff.sh.in").read_text()
    for key, value in (("V3_CHECKS", checks), ("CMDLINE_SHA", CMDLINE),
                       ("STAGE_SHA", sha(stage.encode())), ("STAGE", stage.rstrip("\n"))):
        template = once(template, f"__{key}__", value)
    template = template.replace("__MSM_SHA__", msm_digest).replace("__IRIS_SHA__", IRIS)
    before, after = template.split("# __REMOUNT__\n")
    if stock is None:
        root = (HERE / "userdata-root.sh").read_text()
    else:
        # Pinned reconstructions use the original template from the stock
        # archive, independent of the source used for new trial images.
        with stock.open("rb") as archive:
            original = subprocess.check_output(
                ["cpio", "-i", "--quiet", "--to-stdout", "bin/userdata-root"], stdin=archive)
        if sha(original) != "4bc4ffcfc6d9abd3b9055b106fcd9765344a96fc386882a39767a84476794b60":
            raise ValueError("wrong archived userdata handoff")
        root = original.decode("ascii")
    root = once(root, "umount /newroot\nenable_userdata", before + "umount /newroot\nenable_userdata")
    return once(root, "for m in dev proc sys run;", after + "for m in dev proc sys run;").encode()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ("iris_v3", "modules", "kernel_config", "output"):
        parser.add_argument(arg, type=Path)
    parser.add_argument("--stock", type=Path, help="use the archived #4 template for exact reconstruction")
    args = parser.parse_args()
    data = render(args.iris_v3, args.modules, args.kernel_config, stock=args.stock)
    with args.output.open("xb") as dest:
        dest.write(data)
