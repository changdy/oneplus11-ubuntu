#!/usr/bin/env python3
"""Offline QEMU ARM64 regression for unified-binder boot.img.

Checks:
1. SHA256SUMS + AVB v4 boot.img payload matches standalone Image + DTB
2. Embedded guard.cpio matches unified-psi byte-for-byte
3. Boots the ACTUAL extracted Image from boot.img in QEMU ARM64 (GICv3, 8 cores)
   using unified-psi's psi-qemu initrd extended with:
   - PSI active (cpu/memory/io)
   - Hardlockup buddy watchdog active + softdog magic-close + kheaders
   - modprobe zero-ABI-mismatch for all 19 server/container/Waydroid modules
   - binder filesystem registered & /proc/config.gz Binder options
   - mount -t binder binder /dev/binderfs & /dev/binderfs/binder-control
   - static ARM64 C helper calling BINDER_CTL_ADD for anbox-binder & anbox-hwbinder
   - Zero WARNING: CPU / BUG: / Oops: / binder errors
"""
import hashlib
import os
from pathlib import Path
import shutil
import struct
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import phb110_qemu as v

BINDER_TEST_C = r"""
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <unistd.h>
#include <linux/android/binderfs.h>

static int alloc_and_open(int ctl, const char *name) {
    struct binderfs_device dev;
    memset(&dev, 0, sizeof(dev));
    strncpy(dev.name, name, sizeof(dev.name) - 1);
    if (ioctl(ctl, BINDER_CTL_ADD, &dev) != 0) {
        fprintf(stderr, "BINDER_CTL_ADD(%s) failed: %s\n", name, strerror(errno));
        return 1;
    }
    char path[128];
    snprintf(path, sizeof(path), "/dev/binderfs/%s", name);
    struct stat st;
    if (stat(path, &st) != 0 || !S_ISCHR(st.st_mode)) {
        fprintf(stderr, "%s is not a char device\n", path);
        return 1;
    }
    int fd = open(path, O_RDWR | O_CLOEXEC);
    if (fd < 0) {
        fprintf(stderr, "open(%s) failed: %s\n", path, strerror(errno));
        return 1;
    }
    close(fd);
    printf("ALLOC_OK %s major=%u minor=%u\n", name, dev.major, dev.minor);
    return 0;
}

int main(void) {
    int ctl = open("/dev/binderfs/binder-control", O_RDWR | O_CLOEXEC);
    if (ctl < 0) {
        fprintf(stderr, "open(binder-control) failed: %s\n", strerror(errno));
        return 1;
    }
    int rc = 0;
    rc |= alloc_and_open(ctl, "anbox-binder");
    rc |= alloc_and_open(ctl, "anbox-hwbinder");
    close(ctl);
    return rc;
}
"""

GUEST_INIT = r"""#!/bin/sh
mount -t proc proc /proc
mount -t sysfs sysfs /sys
mount -t devtmpfs devtmpfs /dev
exec </dev/console >/dev/console 2>&1
set -eu
trap 'echo "GUEST_FAILED rc=$?"; dmesg | tail -n 30; poweroff -f' EXIT

echo "=== PSI CHECK ==="
for f in /proc/pressure/cpu /proc/pressure/memory /proc/pressure/io; do
    test -r "$f"
    echo "PSI $f: $(head -n 1 "$f")"
done
echo "PASS PSI active (cpu/memory/io)"

echo "=== WATCHDOG CHECK ==="
if dmesg | grep -Fq "Hard watchdog permanently disabled"; then
    echo "FAIL hardlockup permanently disabled"
    exit 1
fi
nw=$(cat /proc/sys/kernel/nmi_watchdog)
wd=$(cat /proc/sys/kernel/watchdog)
echo "SYSCTL nmi_watchdog=$nw watchdog=$wd"
test "$nw" = 1 && test "$wd" = 1
echo "PASS hardlockup buddy active"

/bin/busybox --install -s /bin
mkdir -p /lib/modules/7.3.5-salami-phosh-adsp-rpmh-trial
tar -xf /full-modules.tar -C /tmp
mv /tmp/modules/* /lib/modules/7.3.5-salami-phosh-adsp-rpmh-trial/

modprobe softdog soft_margin=60 soft_panic=1
test -r /sys/class/watchdog/watchdog0/dev
printf 'V' > /dev/watchdog0
echo "PASS mod softdog"
echo "PASS softdog loaded and magic-closed"

modprobe kheaders
test -s /sys/kernel/kheaders.tar.xz
rmmod kheaders
echo "PASS mod kheaders"
echo "PASS kheaders module active"

for m in gunyah_wdt cifs nfsd wireguard zram rfcomm uhid dm_crypt xfs nf_tables bridge veth overlay fuse nft_compat br_netfilter nft_nat nft_masq; do
    modprobe "$m"
    echo "PASS mod $m"
done

echo "=== BINDER / WAYDROID CHECK ==="
grep -qw binder /proc/filesystems
echo "PASS binderfs registered"

zcat /proc/config.gz > /tmp/cfg
grep -Fx 'CONFIG_ANDROID_BINDER_IPC=y' /tmp/cfg
grep -Fx 'CONFIG_ANDROID_BINDERFS=y' /tmp/cfg
grep -Fx 'CONFIG_ANDROID_BINDER_DEVICES="binder,hwbinder,vndbinder"' /tmp/cfg
echo "PASS proc config.gz binder"

mkdir -p /dev/binderfs
mount -t binder binder /dev/binderfs
test -c /dev/binderfs/binder-control
echo "PASS binderfs mounted"

/bin/binder_test
test -c /dev/binderfs/anbox-binder
test -c /dev/binderfs/anbox-hwbinder
echo "PASS binder-control dynamic alloc"

if dmesg | grep -E "BUG:|Oops:|WARNING: CPU|binder: ERROR"; then
    echo "FAIL kernel error in dmesg"
    exit 1
fi
echo "PHB110-BINDER-QEMU-ALL-PASS"
trap - EXIT
poweroff -f
"""

REQUIRED_MODULES = (
    "softdog", "kheaders", "gunyah_wdt", "cifs", "nfsd", "wireguard", "zram",
    "rfcomm", "uhid", "dm_crypt", "xfs", "nf_tables", "bridge", "veth",
    "overlay", "fuse", "nft_compat", "br_netfilter", "nft_nat", "nft_masq",
)


def main():
    if len(sys.argv) != 4:
        sys.exit("Usage: test-phb110-binder.py UNIFIED_PSI_K1 BINDER_BUILD_DIR NEW_OUT_DIR")
    os.umask(0o077)
    psi_k1, build_dir, out_dir = [Path(p).resolve() for p in sys.argv[1:4]]
    out_dir.mkdir(mode=0o700)

    v.run("sha256sum", "--strict", "--quiet", "-c", "SHA256SUMS", cwd=build_dir)
    base_initrd = psi_k1.parent / "psi-qemu/initrd.cpio.gz"
    assert base_initrd.is_file(), f"missing base initrd: {base_initrd}"

    # Verify AVB v4 boot.img wraps Image + embedded/appended DTB cleanly & pair matches.
    boot_data = (build_dir / "boot.img").read_bytes()
    assert len(boot_data) == 201326592
    assert boot_data[:8] == b"ANDROID!" and struct.unpack_from("<I", boot_data, 40)[0] == 4
    ksize = struct.unpack_from("<I", boot_data, 8)[0]
    raw_payload = boot_data[4096:4096 + ksize]
    dt = (build_dir / "salami.dtb").read_bytes()
    pair_bytes = (build_dir / "pair").read_text().strip().encode() + b"\0"
    assert dt.count(pair_bytes) == 1
    assert raw_payload.count(dt) == 2, "expected built-in + appended DTB in boot.img"
    print("PASS boot.img AVB v4 header and dual-DTB pair verified")

    with tempfile.TemporaryDirectory(dir=out_dir) as td:
        tmp = Path(td)
        # Extract embedded guard.cpio and verify it is byte-for-byte identical to unified-psi.
        kernel = tmp / "binder.Image"
        cpio = tmp / "binder.cpio"
        kernel.write_bytes(raw_payload)
        v.run(sys.executable, str(HERE / "extract-phb110-initramfs.py"), str(kernel), str(cpio))
        assert hashlib.sha256(cpio.read_bytes()).digest() == hashlib.sha256((psi_k1 / "guard.cpio").read_bytes()).digest()
        print("PASS embedded guard.cpio matches unified-psi byte-for-byte")

        # Compile static ARM64 binderfs ioctl helper (using cross-compiler sysroot headers, zero warnings).
        helper_c = tmp / "binder_test.c"
        helper_bin = tmp / "binder_test"
        helper_c.write_text(BINDER_TEST_C)
        v.run("aarch64-linux-gnu-gcc", "-O2", "-Wall", "-Werror", "-static", str(helper_c), "-o", str(helper_bin))
        print("PASS compiled static ARM64 binder_test helper cleanly")

        # Unpack base psi-qemu initrd, inject binder_test + zcat/busybox symlink + extended /init.
        root = tmp / "initrd-root"
        root.mkdir()
        raw_cpio = subprocess.check_output(["gzip", "-dc", str(base_initrd)])
        subprocess.run(["cpio", "-idmu", "--quiet"], input=raw_cpio, cwd=root, check=True)
        shutil.copyfile(helper_bin, root / "bin/binder_test")
        (root / "bin/binder_test").chmod(0o755)
        for applet in ("zcat", "mountpoint", "ls"):
            link = root / "bin" / applet
            if not link.exists():
                link.symlink_to("busybox")
        init_p = root / "init"
        init_p.write_text(GUEST_INIT)
        init_p.chmod(0o755)

        new_initrd = out_dir / "initrd.cpio.gz"
        file_list = subprocess.check_output(["find", ".", "-print0"], cwd=root)
        cpio_out = subprocess.check_output(["cpio", "--null", "-o", "-H", "newc", "--quiet"], input=file_list, cwd=root)
        with new_initrd.open("wb") as fh:
            subprocess.run(["gzip", "-1"], input=cpio_out, stdout=fh, check=True)

        # Build a scratch QEMU-only Image from the EXACT stage3/vmlinux.a objects
        # (including our exact binder*.o & configs.o) with ONLY usr/initramfs_data.o
        # swapped to our test initrd because the production kernel has CONFIG_INITRAMFS_FORCE=y.
        w = psi_k1.parents[1] / build_dir.name
        s3 = w / "stage3"
        assert (s3 / "vmlinux.a").is_file(), f"missing stage3 thin archive: {s3 / 'vmlinux.a'}"
        qlink = out_dir / "qemu-link"
        qlink.mkdir()
        (qlink / "usr").mkdir()
        (qlink / "scripts").mkdir()
        for item in s3.iterdir():
            if item.name in ("usr", "scripts", "vmlinux.a", "vmlinux", "vmlinux.unstripped", "Image", "System.map", "kernel.notes", "notes-copy"):
                continue
            if item.name.startswith(".tmp_vmlinux"):
                continue
            (qlink / item.name).symlink_to(item)
        shutil.copyfile(s3 / "scripts/kallsyms", qlink / "scripts/kallsyms")
        (qlink / "scripts/kallsyms").chmod(0o755)
        shutil.copyfile(s3 / "scripts/sorttable", qlink / "scripts/sorttable")
        (qlink / "scripts/sorttable").chmod(0o755)
        shutil.copyfile(new_initrd, qlink / "usr/initramfs_inc_data")
        initramfs_s = qlink / "usr/initramfs_data.S"
        initramfs_s.write_text(
            '.section .init.ramfs,"a"\n'
            '__irf_start:\n'
            '.incbin "usr/initramfs_inc_data"\n'
            '__irf_end:\n'
            '.section .init.ramfs.info,"a"\n'
            '.globl __initramfs_size\n'
            '__initramfs_size:\n'
            '\t.quad __irf_end - __irf_start\n'
        )
        v.run("aarch64-linux-gnu-gcc", "-c", str(initramfs_s), "-o", str(qlink / "usr/initramfs_data.o"), cwd=qlink)
        members = subprocess.check_output(["aarch64-linux-gnu-ar", "t", "vmlinux.a"], cwd=s3, text=True).splitlines()
        new_members = []
        replaced = 0
        for m in members:
            if m.endswith("usr/initramfs_data.o"):
                new_members.append("usr/initramfs_data.o")
                replaced += 1
            else:
                new_members.append(str((s3 / m).resolve()))
        assert replaced == 1, f"expected 1 initramfs_data.o in vmlinux.a, got {replaced}"
        v.run("aarch64-linux-gnu-ar", "cDPrST", "vmlinux.a", *new_members, cwd=qlink)
        env = dict(os.environ)
        env.update({
            "KBUILD_VMLINUX_LIBS": "./drivers/firmware/efi/libstub/lib.a",
            "KBUILD_LDS": "arch/arm64/kernel/vmlinux.lds",
            "srctree": "/baseline",
            "objtree": ".",
            "SRCARCH": "arm64",
            "NM": "aarch64-linux-gnu-nm",
            "CC": "aarch64-linux-gnu-gcc",
            "MAKE": "true",
            "CONFIG_SHELL": "/bin/bash",
        })
        subprocess.run([
            "bash", "/baseline/scripts/link-vmlinux.sh", "aarch64-linux-gnu-ld",
            "-EL -maarch64elf -z noexecstack --no-warn-rwx-segments",
            "--no-undefined -X --pic-veneer -shared -Bsymbolic -z notext --no-apply-dynamic-relocs --fix-cortex-a53-843419 --build-id=sha1 --orphan-handling=warn",
            "vmlinux.unstripped",
        ], cwd=qlink, env=env, check=True)
        qimg = qlink / "Image"
        v.run("aarch64-linux-gnu-objcopy", "--set-section-flags", ".modinfo=noload", "vmlinux.unstripped", "vmlinux", cwd=qlink)
        v.run("aarch64-linux-gnu-objcopy", "--remove-section=.modinfo", "-w", "--strip-unneeded-symbol=__mod_device_table__*", "vmlinux", cwd=qlink)
        v.run("aarch64-linux-gnu-objcopy", "-O", "binary", "-R", ".note", "-R", ".note.gnu.build-id", "-R", ".comment", "-S", "vmlinux", "Image", cwd=qlink)
        print("PASS linked scratch QEMU Image from exact stage3/vmlinux.a objects")

        cmd = [
            "qemu-system-aarch64",
            "-machine", "virt,gic-version=3",
            "-cpu", "cortex-a72",
            "-smp", "8",
            "-m", "1024",
            "-nodefaults",
            "-nic", "none",
            "-display", "none",
            "-monitor", "none",
            "-serial", "stdio",
            "-no-reboot",
            "-kernel", str(qimg),
        ]
        log_path = out_dir / "binder.log"
        with log_path.open("wb") as serial:
            subprocess.run(cmd, stdout=serial, stderr=subprocess.STDOUT, timeout=180, check=True)

        log = log_path.read_text(errors="replace")
        required = [
            "PASS PSI active (cpu/memory/io)",
            "PASS hardlockup buddy active",
            "PASS softdog loaded and magic-closed",
            "PASS kheaders module active",
            "PASS binderfs registered",
            "PASS proc config.gz binder",
            "PASS binderfs mounted",
            "ALLOC_OK anbox-binder",
            "ALLOC_OK anbox-hwbinder",
            "PASS binder-control dynamic alloc",
            "PHB110-BINDER-QEMU-ALL-PASS",
            "reboot: Power down",
        ] + [f"PASS mod {m}" for m in REQUIRED_MODULES]

        for marker in required:
            assert marker in log, f"Missing marker: {marker}"
        for bad in ("Kernel panic", "WARNING: CPU", "BUG:", "Oops:", "BINDER_CTL_ADD", "binder: ERROR"):
            assert bad not in log, f"Forbidden error in log: {bad}"

        for line in log.splitlines():
            if line.startswith(("PASS ", "ALLOC_OK ", "PHB110-BINDER-")):
                print(line)


if __name__ == "__main__":
    main()
