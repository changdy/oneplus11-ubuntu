#!/usr/bin/env python3
"""Offline: actual trial image, virtio IRQ delivery, PHB110 identity fixture."""
import io
import os
from pathlib import Path
import re
import runpy
import shutil
import sys
import tempfile

import phb110_qemu as v

HERE = Path(__file__).resolve().parent
VOICE = runpy.run_path(str(HERE / "test-phb110-usb-voice.py"))
LAB = VOICE["lab"]


def virt_board(tmp, kernel, tools):
    # QEMU virt advertises edge SPIs by default. Configure the two synthetic
    # block transports as level-high in the guest DT, like apps_rsc and UFS.
    # No phone DT or IRQ descriptor is changed. The guest still checks the
    # actual GIC type and per-CPU completion counters after issuing disk I/O.
    dtb = tmp / "virt.dtb"
    v.run("qemu-system-aarch64", "-machine", f"virt,gic-version=3,dumpdtb={dtb}",
          "-cpu", "cortex-a72", "-smp", "8", "-m", "1024", "-nodefaults",
          "-nic", "none", "-display", "none", "-monitor", "none", "-serial",
          "stdio", "-kernel", kernel, timeout=30)
    dtc = tools / "dtc"
    source = v.run(dtc, "-q", "-I", "dtb", "-O", "dts", dtb, capture_output=True).stdout
    source, count = re.subn(rb"(virtio_mmio@\w+ \{[^{}]*interrupts = <0x00 0x2[ab] )0x01>;",
                            rb"\g<1>0x04>;", source)
    assert count == 2
    v.run(dtc, "-q", "-I", "dts", "-O", "dtb", "-o", dtb, input=source)
    return dtb


def test(base, pkg, out):
    out.mkdir(mode=0o700)
    mode = (pkg / "irq-trial").read_text().strip()
    assert mode in ("--irq-watch", "--irq-split")
    mode = mode.removeprefix("--irq-")
    v.run("sha256sum", "--strict", "--quiet", "-c", "SHA256SUMS", cwd=pkg)
    with tempfile.TemporaryDirectory(dir=out) as name:
        tmp = Path(name)
        kernel, cpio = VOICE["checked_payload"](pkg, tmp, mode)
        busybox = v.archive_member(cpio, "bin/busybox")
        layout = v.archive_member(cpio, "etc/ufs-layout")
        irq = v.archive_member(cpio, "bin/phb110-irq")
        assert irq == (HERE.parent / "initramfs/phb110-irq.sh").read_bytes()
        hook = v.archive_member(cpio, "bin/userdata-root").decode()
        assert hook.count("/bin/sh /bin/phb110-irq ") == 1
        assert hook.index("&& full_prepare ||") < hook.index(
            f'if [ "$board" = salami ]; then\n    if /bin/sh /bin/phb110-irq {mode} '
        ) < hook.index("\nenable_userdata\n")
        assert b"Salami IRQ %s slots=" in kernel.read_bytes()

        def customize(tree):
            (tree / "etc/phb110-irq").write_bytes(irq)
            shutil.copyfile(HERE / "phb110-irq-guest.sh", tree / "etc/irq-test")
            init = tree / "sbin/init"
            init.write_text(init.read_text().replace("echo ok >", """
if grep -Fq 'IRQ trial' /run/evidence/report.txt; then exit 1; fi
echo 'PASS board gate'
/bin/sh /etc/irq-test
echo ok >"""))

        root = LAB["make_guest"](tmp, busybox, "IRQ", pkg, customize=customize)
        disks = v.prepare_disks(tmp, layout, root, root, io.StringIO())[0]
        views = v.overlays(tmp, mode, disks)
        dtb = virt_board(tmp, kernel, base / "work/kernel-build/scripts/dtc")
        log = v.boot(kernel, views, out, mode, 160, dtb=dtb, machine="virt,gic-version=3", cpus=8)
        v.verify_maps(views, out, mode, positive=True)
        for marker in ("PASS board gate", "PASS rejected duplicate", "PASS rejected shared",
                       "PASS rejected wrong-board", "PASS rejected wrong-spi", "PASS rejected offline",
                       "PASS custom affinity preserved", "PHB110 IRQ split rollback", "PASS rejected stale",
                       "PASS GICv3 routed virtio0", "PASS GICv3 routes restored", "PHB110-LAB-PASS-IRQ"):
            assert marker in log, marker
        for error in ("IRQ restore failed", "WARNING: CPU", "BUG:", "Oops:"):
            assert error not in log, error
        for line in log.splitlines():
            if line.startswith("PASS "):
                print(line)


if __name__ == "__main__":
    if not __debug__ or len(sys.argv) != 4:
        sys.exit("Usage: test-phb110-irq.py BASE TRIAL NEW_LOG_DIR")
    os.umask(0o077)
    test(*[Path(p).resolve() for p in sys.argv[1:]])
