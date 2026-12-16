#!/usr/bin/env python3
"""Verify actual guest resets of a PHB110 server RAM trial, without a handset."""
import argparse
import io
import json
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import phb110_qemu as vm


def make_root(tmp, source, emergency):
    if emergency:
        root = tmp / "idle"
        for name in ("bin", "sbin", "etc", "proc", "sys", "dev", "run"):
            (root / name).mkdir(parents=True)
        shutil.copyfile(source, root / "bin/busybox")
        (root / "bin/busybox").chmod(0o755)
        (root / "bin/sh").symlink_to("busybox")
        (root / "etc/salami-userdata-build").write_bytes(vm.BUILD_ID)
        init = root / "sbin/init"
        init.write_text("#!/bin/sh\n"
                        "echo SERVER_IDLE_NO_USERSPACE_REBOOT >/dev/console\n"
                        "while :; do /bin/busybox sleep 60; done\n")
        init.chmod(0o755)
    else:
        root = source
        vm.need(root != Path("/") and (root / "etc/salami-userdata-build").read_bytes() == vm.BUILD_ID,
                "expected a disposable Ubuntu systemd fixture with the installed build marker")
        vm.need((root / "sbin/init").resolve().is_relative_to(root) and
                (root / "sbin/init").resolve().name == "systemd", "wrong systemd init")
        units = root / "etc/systemd/system"
        vm.need(not list(units.glob("salami-rpmh-trial-return.*")) and
                not (units / "multi-user.target.wants/salami-server-test.service").is_symlink(),
                "remove all test timer overrides and automatic shutdown fixtures from the copy")
    fs = tmp / "root.ext4"
    vm.run("truncate", "-s", "48M" if emergency else "6G", fs)
    vm.run("mkfs.ext4", "-q", "-b", "4096", "-F", "-d", root, fs)
    return fs


def reset(trial, out, disks, emergency, *, kernel=None, dtb=None):
    deadline = 360 if dtb else 180
    serial = out / "serial.log"
    qmp = out / "qmp.jsonl"
    cmd = ["qemu-system-aarch64", "-machine", "virt,gic-version=3", "-cpu", "cortex-a72",
           "-smp", "2" if emergency else "4", "-m", "1024" if emergency else "3072",
           "-nodefaults", "-nic", "none", "-display", "none", "-monitor", "none", "-no-reboot",
           "-qmp", "stdio", "-serial", f"file:{serial}", "-kernel", str(kernel or trial / "Image-rpmh-ram")]
    if dtb:
        cmd.extend(["-dtb", str(dtb)])
    for lun, disk in disks.items():
        cmd += ["-drive", f"if=none,id=lun{lun},format=qcow2,file={disk}", "-device",
                f"virtio-blk-device,drive=lun{lun},serial=salami-qemu-lun{lun},"
                f"logical_block_size={vm.BLOCK},physical_block_size={vm.BLOCK}"]
    (out / "command.json").write_text(json.dumps(cmd, indent=2) + "\n")
    with qmp.open("wb") as events, (out / "stderr.log").open("wb") as errors:
        with subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=events, stderr=errors) as guest:
            try:
                guest.stdin.write(b'{"execute":"qmp_capabilities"}\n')
                guest.stdin.flush()
                vm.need(guest.wait(timeout=680 if emergency else deadline + 245) == 0, "QEMU exited abnormally")
            finally:
                if guest.poll() is None:
                    guest.kill()
                    guest.wait()
    vm.verify_maps(disks, out, "reset", positive=False)
    records = [json.loads(line) for line in qmp.read_text().splitlines()]
    shutdown = [rec["data"] for rec in records if rec.get("event") == "SHUTDOWN"]
    vm.need(len(shutdown) == 1 and shutdown[0].get("guest") is True and
            shutdown[0].get("reason") == "guest-reset", "QMP did not observe a guest reset")
    log = serial.read_text(errors="replace")
    vm.need("UFS-TRIAL ACCEPT " in log and "salami-trial-reset: armed for 480 seconds" in log
            and "Kernel panic" not in log and "Oops:" not in log, "boot or reset failure")
    overdue = "salami-trial-reset: eight-minute deadline reached"
    if emergency:
        vm.need("SERVER_IDLE_NO_USERSPACE_REBOOT" in log, "idle init was not reached")
        pattern, low, high = re.escape(overdue), 479, 485
    else:
        vm.need(overdue not in log and "reboot: Restarting system" in log,
                "expected normal reboot without the emergency timer")
        pattern = r"systemd\[1\]: Starting salami-rpmh-trial-return\.service"
        low, high = deadline - 1, deadline + 10
    if dtb and not emergency:
        match = re.search(r"QEMU_RETURN_AT ([0-9.]+)", log)
        restart = re.search(r"\[\s*([0-9.]+)\] reboot: Restarting system", log)
        vm.need(match and restart and float(match[1]) <= float(restart[1]) < 480,
                "expected a timer witness followed by normal restart")
    else:
        match = re.search(r"^\[\s*([0-9.]+)\] " + pattern, log, re.MULTILINE)
    vm.need(match and low <= float(match[1]) <= high, "return did not fire in the expected boot-time window")
    print(f"PASS trigger={match[1]}s QMP guest-reset, no writes on six LUNs")
    return log


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("trial", type=Path)
    parser.add_argument("out", type=Path)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--busybox", type=Path, help="ARM64 static BusyBox for the emergency deadline test")
    mode.add_argument("--systemd-root", type=Path, help="disposable ARM64 Ubuntu root for the normal timer")
    args = parser.parse_args()
    trial, out = args.trial.resolve(strict=True), args.out.resolve()
    source = (args.busybox or args.systemd_root).resolve(strict=True)
    emergency = args.busybox is not None
    os.umask(0o077)
    out.mkdir()
    vm.run("sha256sum", "--strict", "--quiet", "-c", "SHA256SUMS", cwd=trial)
    vm.need((trial / "build-id.txt").read_text().startswith("server-rpmh-ram-")
            and (trial / "trial-reset.txt").read_text().strip() == "8min", "not a server trial")
    with (trial / "boot-rpmh-ram.img").open("rb") as boot:
        header = boot.read(4096)
        length, ramdisk = struct.unpack_from("<II", header, 8)
        vm.need(header[:8] == b"ANDROID!" and struct.unpack_from("<I", header, 40)[0] == 4
                and ramdisk == 0 and boot.read(length) == (trial / "Image-rpmh-ram").read_bytes()
                + (trial / "salami.dtb").read_bytes(), "wrong kernel or DTB in Android boot package")
    with tempfile.TemporaryDirectory(dir=out) as work:
        tmp = Path(work)
        fs = make_root(tmp, source, emergency)
        normal, _, _ = vm.prepare_disks(tmp, (trial / "ufs-layout").read_bytes(), fs, None, io.StringIO())
        reset(trial, out, vm.overlays(tmp, "reset", normal), emergency)


if __name__ == "__main__":
    main()
