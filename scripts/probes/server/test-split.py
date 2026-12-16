#!/usr/bin/env python3
"""Boot a complete PHB110 split server image on six disposable GPT disks."""
import argparse
import io
import os
from pathlib import Path
import re
import runpy
import shutil
import sys
import tempfile

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[2]
sys.path.insert(0, str(HERE.parent))
import phb110_qemu as vm

usb = runpy.run_path(str(HERE.parent / "test-phb110-usb-voice.py"))
lab, pair = usb["lab"], usb["pair"]
reset = runpy.run_path(str(HERE / "test-return.py"))["reset"]
TESTS = ("check-ram.sh", "kernel-checks.sh", "direct-io.py", "container-network.sh", "check-docker-netns.sh")
BUSYBOX = "52151e7f322f926b64049cdaa1410dc3ea6485525e0624b05813791c219ae933"


def fixture(tmp, source, trial, emergency):
    marker = (trial / "build-id.txt").read_text().strip()
    vm.need(re.fullmatch(r"split1-server-[0-9a-f]{16}", marker), "wrong boot type")
    vm.need(source != Path("/") and (source / "etc/salami-userdata-build").read_bytes() == vm.BUILD_ID,
            "expected disposable Ubuntu fixture")
    bb = source / "opt/test/busybox"
    vm.need(vm.digest(bb.read_bytes()) == BUSYBOX, "wrong test program")
    tree = tmp / "ubuntu"
    if emergency:
        for name in ("bin", "dev", "proc", "run", "sbin", "sys", "etc", "usr/lib/firmware/qcom/sm8550"):
            (tree / name).mkdir(parents=True)
        shutil.copy2(bb, tree / "bin/busybox")
        (tree / "bin/sh").symlink_to("busybox")
        (tree / "etc/salami-userdata-build").write_bytes(vm.BUILD_ID)
        top = "usr/lib/firmware/qcom/sm8550/salamisnd-tplg.bin"
        shutil.copy2(source / top, tree / top)
        init = tree / "sbin/init"
        init.write_text("#!/bin/sh\necho SERVER_IDLE_NO_USERSPACE_REBOOT >/dev/console\n"
                        "while :; do /bin/busybox sleep 60; done\n")
        init.chmod(0o755)
    else:
        vm.run("cp", "-a", source, tree)
        vm.need((tree / "sbin/init").resolve().is_relative_to(tree) and
                (tree / "sbin/init").resolve().name == "systemd", "wrong systemd init")
    # Supply the same installed files that the unmodified guard expects.
    for path in ("etc", "usr", "usr/lib", "usr/local", "etc/systemd", "etc/systemd/system"):
        vm.need((tree / path).resolve() == tree / path, "indirect fixture path")
    shutil.copytree(REPO / "config/phb110-iris-v3", tree, dirs_exist_ok=True)
    (tree / "SHA256SUMS").rename(tree / "usr/local/lib/salami-iris-boot/SHA256SUMS")
    units = tree / "etc/systemd/system"
    wants = units / "sysinit.target.wants"
    wants.mkdir(exist_ok=True)
    (wants / "salami-iris-boot.service").symlink_to("../salami-iris-boot.service")
    for name, relative in lab["paths"].items():
        target = tree / lab["drivers"] / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(vm.BUILD / "regression-20261212/pair-mdss-1/reference" / name, target)
    shutil.copytree(trial / "installed", tree, dirs_exist_ok=True)
    vm.run("sha256sum", "--strict", "--quiet", "-c", trial / "installed.sha256", cwd=tree)
    if not emergency:
        target = tree / "opt/ram-check"
        target.mkdir()
        for path in TESTS:
            shutil.copyfile(HERE / path, target / path)
        shutil.copy2(bb, target / "busybox")
        vm.need(not list(units.glob("salami-rpmh-trial-return.*")), "unexpected return override")
        # systemd can redirect its own status messages to journald. Report
        # the actual trigger on the virtual UART without changing the timer.
        probe = units / "salami-rpmh-trial-return.service.d"
        probe.mkdir(mode=0o755)
        witness = probe / "50-qemu-witness.conf"
        witness.write_text("[Service]\nExecStartPre=/bin/sh -ec "
                           "'echo QEMU_RETURN_AT $(cut -d\" \" -f1 /proc/uptime) >/dev/ttyAMA0'\n")
        witness.chmod(0o644)
        (units / "salami-ram-check.service").write_text(f"""[Unit]
After=local-fs.target swap.target docker.service cockpit.socket salami-rpmh-trial-return.timer network.target
[Service]
Type=simple
RuntimeDirectory=salami-ram-check
RuntimeDirectoryMode=0700
ExecStartPre=/usr/bin/cp -a /opt/ram-check/. /run/salami-ram-check/
ExecStart=/usr/bin/bash /run/salami-ram-check/check-ram.sh {marker}
StandardOutput=tty
StandardError=inherit
TTYPath=/dev/ttyAMA0
""")
        (units / "salami-ram-check.service").chmod(0o644)
        (units / "multi-user.target.wants/salami-ram-check.service").symlink_to("../salami-ram-check.service")
    fs = tmp / "root.ext4"
    vm.run("truncate", "-s", "96M" if emergency else "6G", fs)
    vm.run("mkfs.ext4", "-q", "-b", "4096", "-F", "-d", tree, fs)
    return fs


def virt(tmp, tools, kernel, tag, cpus, ram):
    dtb, final = tmp / "virt.dtb", tmp / "pair.dtb"
    vm.run("qemu-system-aarch64", "-machine", f"virt,gic-version=3,dumpdtb={dtb}",
           "-cpu", "cortex-a72", "-smp", str(cpus), "-m", str(ram), "-nodefaults", "-nic", "none",
           "-display", "none", "-monitor", "none", "-serial", "stdio", "-kernel", kernel, timeout=20)
    pair["attach"](tools, dtb, final, tag)
    return final


def test(base, trial, source, out, mode):
    out.mkdir()
    emergency = mode != "systemd"
    with tempfile.TemporaryDirectory(dir=out) as work:
        tmp = Path(work)
        kernel, data = usb["checked_payload"](trial, tmp, "split")
        tag = (trial / "combined/pair").read_text().strip()
        pair["builtin"](kernel.read_bytes(), trial / "kernel-build-upper/System.map", (trial / "salami.dtb").read_bytes())
        vm.need(tag == vm.digest((trial / "kernel.notes").read_bytes()) + " " +
                vm.digest((trial / "combined/runtime.sha256").read_bytes()) and
                tag.encode() + b"\0" in (trial / "salami.dtb").read_bytes(), "unpaired image")
        guard = (trial / "guard-handoff").read_text()
        vm.need("--setrw" not in guard and "ro,noload" in guard and "/bin/phb110-irq split" in guard,
                "unexpected root or IRQ mode")
        layout = vm.archive_member(data, "etc/ufs-layout")
        del data
        tools = base / "work/kernel-build/scripts/dtc"
        dtb = virt(tmp, tools, kernel, tag, 2 if emergency else 4, 1024 if emergency else 3072)
        fs = fixture(tmp, source, trial, emergency)
        normal, altered, _ = vm.prepare_disks(tmp, layout, fs, None, io.StringIO())
        if mode == "reject":
            for case, marker in (("wrong-gpt", "REJECT LUN 5 GPT mismatch"),
                                 ("wrong-root", "REJECT userdata filesystem"),
                                 ("wrong-pair", "REJECT server voice pair")):
                available = normal.copy()
                target = dtb
                if case == "wrong-pair":
                    target = tmp / "bad.dtb"
                    pair["attach"](tools, tmp / "virt.dtb", target, "0" * 64 + tag[64:])
                else:
                    lun, disk = altered[case]
                    available[lun] = disk
                disks = vm.overlays(tmp, case, available)
                log = vm.boot(kernel, disks, out, case, 160, dtb=target, machine="virt,gic-version=3")
                vm.need(marker in log, f"{case} rejected for unexpected reason")
                vm.verify_maps(disks, out, case, positive=False)
                print("PASS", case, marker, "zero writes", flush=True)
            return
        log = reset(trial, out, vm.overlays(tmp, "reset", normal), emergency, kernel=kernel, dtb=dtb)
        for expected in ("Full paired module tree active", "MM pair active", "USB voice pair active"):
            vm.need(expected in log, f"missing {expected}")
        if not emergency:
            vm.need("SALAMI_RAM_FAIL" not in log and "DOCKER_PRIVATE_PASS" in log, "server test failure")
            finish = re.search(r"SALAMI_RAM_PASS uptime=([0-9.]+)", log)
            vm.need(finish and float(finish[1]) < 360, "incomplete or late server tests")
            print("PASS eight checks on one Ubuntu boot, completed at", finish[1], "seconds")


if __name__ == "__main__":
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ("base", "trial", "source", "out"):
        parser.add_argument(arg, type=Path)
    parser.add_argument("mode", choices=("systemd", "emergency", "reject"))
    args = parser.parse_args()
    test(args.base.resolve(True), args.trial.resolve(True), args.source.resolve(True), args.out.resolve(), args.mode)
