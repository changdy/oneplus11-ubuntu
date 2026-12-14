#!/usr/bin/env python3
"""Build the reversible, stock-kernel-only PHB110 userspace configuration."""
import argparse
import hashlib
from pathlib import Path
import runpy

here = Path(__file__).resolve().parent
boot = runpy.run_path(str(here / "prepare-salami-iris-boot.py"))
base = Path("usr/local/lib/salami-iris-boot")
unit = "salami-iris-boot.service"
arm = "usr/lib/aarch64-linux-gnu"
module = Path("usr/lib/modules/7.3.5-salami-phosh-adsp-rpmh-trial/kernel/drivers/media/platform/qcom/iris/qcom-iris.ko")


def section(script, marker):
    start = b"<<'" + marker + b"'\n"
    end = b"\n" + marker + b"\n"
    if script.count(start) != 1 or script.count(end) != 1:
        raise ValueError("unexpected handoff section " + marker.decode())
    return script.split(start)[1].split(end)[0] + b"\n"


def environment(data):
    header, *lines = data.splitlines()
    if header != b"[Service]" or not lines or not all(line.startswith(b"Environment=") for line in lines):
        raise ValueError("unexpected environment drop-in")
    return b"".join(line.removeprefix(b"Environment=") + b"\n" for line in lines)


def prepare(root, driver, out):
    handoff = (here / "initramfs/userdata-root.sh").read_bytes()
    data = boot["render"](root, driver.read_bytes(), handoff, filter_greeter=True)
    if boot["digest"](data) != "c0406f176049dac1bb125e2905b44f8b099d09b578bd30e7794f012c874e07a9":
        raise ValueError("unexpected stock handoff")
    inputs = {
        "sys/kernel/notes": "07fb51531d69b648977993ff4773580f2023714751915d3470815920404f65d3",
        boot["RULE_PATH"]: boot["RULE_SHA"],
        boot["HELPER_PATH"]: boot["HELPER_SHA"],
        module: boot["digest"](driver.read_bytes()),
        **boot["WP_FILES"],
        "etc/greetd/phrog.toml": "1942f3083619033af02aea945708f6a27f0ebfbe1cedfb4a44e51cafd0183a4e",
        "usr/lib/systemd/system/user@.service": "3e64dd11e1f9f5b39e31b689adecebf6f2e79153d271acd4c55172002e468236",
        arm + "/gstreamer-1.0/libgstvideo4linux2.so":
            "96a29d0c2f0d6a8462f9c6852772ea7b3243d18c8a0e6dddcb489a702ce8f29f",
        arm + "/gstreamer1.0/gstreamer-1.0/gst-plugin-scanner":
            "2855f46b406b1a7dd7b5bfa1fe99ab4c97ae797f624485a5b5605d77dc7dce6c",
    }
    files = {
        base / boot["RULE_PATH"].name: section(data, b"END_SALAMI_V4L"),
        base / "identify": section(data, b"END_SALAMI_HELPER"),
        base / "cameras.conf": section(data, b"END_SALAMI_WP"),
        base / "wireplumber.env": environment(section(data, b"END_SALAMI_UNIT")),
        base / "greeter.env": environment(section(data, b"END_SALAMI_GST")),
    }
    inputs.update({path: boot["digest"](value) for path, value in files.items()})
    paths = " ".join(f"/{path}" for path in inputs)
    checks = "\n".join(f"{value}  /{path}" for path, value in inputs.items())
    stage = (here / "salami-iris-installed.sh.in").read_bytes()
    if stage.count(b"__INPUT_CHECKS__") != 1 or stage.count(b"__INPUT_PATHS__") != 1:
        raise ValueError("missing verification block")
    files[base / "stage"] = stage.replace(b"__INPUT_PATHS__", paths.encode()).replace(b"__INPUT_CHECKS__", checks.encode())
    for service, key in (("system/user@100", "greeter"), ("user/wireplumber", "wireplumber")):
        dest = Path("etc/systemd") / (service + ".service.d") / "99-salami-iris.conf"
        files[dest] = f"[Service]\nEnvironmentFile=-/run/salami-iris-udev/{key}.env\n".encode()
    files[Path("etc/systemd/system") / unit] = b"""[Unit]
Description=Prepare PHB110 video discovery before udev coldplug
DefaultDependencies=no
Before=systemd-udevd.service systemd-udev-trigger.service sysinit.target

[Service]
Type=oneshot
ExecStart=/usr/local/lib/salami-iris-boot/stage
TimeoutStartSec=20s
RemainAfterExit=yes

[Install]
WantedBy=sysinit.target
"""
    out.mkdir()
    manifest = []
    for name, content in sorted(files.items()):
        file = out / name
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(content)
        file.chmod(0o755 if name.name in ("stage", "identify") else 0o644)
        manifest.append(f"{hashlib.sha256(content).hexdigest()}  {name}\n")
    (out / "SHA256SUMS").write_text("".join(manifest), encoding="ascii")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reference", type=Path)
    parser.add_argument("stock_module", type=Path)
    parser.add_argument("new_directory", type=Path)
    args = parser.parse_args()
    prepare(args.reference, args.stock_module, args.new_directory)
