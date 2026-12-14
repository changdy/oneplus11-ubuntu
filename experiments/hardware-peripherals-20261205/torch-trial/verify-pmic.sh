#!/bin/bash
set -euo pipefail
if [[ ${1:-} != --private-mounts ]]; then
    exec unshare --mount --propagation private bash "$0" --private-mounts "$@"
fi
shift
mode=${1:?baseline, patched or packaged}
case "$mode" in baseline|patched|packaged) ;; *) exit 2 ;; esac

here=$(cd -- "$(dirname -- "$0")" && pwd)
repo=$(realpath -e "$here/../../..")
base=/opt/salami-build/probe-adsp-ssc-smem-20261205T172817Z/work
boot_image=
if [[ $mode == packaged ]]; then
    read -r build < "$here/phosh-pmic-output.txt"
    build=$(realpath -e "$build")
    [[ $build == /opt/salami-build/phosh-torch-pmic-* ]]
    base=$build/work
    boot_image=$base/kernel-package/boot.img
    (cd "$base/kernel-package" && sha256sum -c SHA256SUMS)
fi
kernel=$base/kernel
out=$base/kernel-build
scratch=$(mktemp -d /tmp/salami-torch-pmic.XXXXXXXX)
cleanup() {
    if mountpoint -q "$out"; then umount "$out"; fi
    if mountpoint -q "$scratch/lower"; then umount "$scratch/lower"; fi
    if mountpoint -q "$scratch"; then umount "$scratch"; fi
    rmdir "$scratch"
}
trap cleanup EXIT
mount -t tmpfs -o mode=0700,size=768M tmpfs "$scratch"
mkdir "$scratch"/{lower,upper,work,modules,fixture}
sha256sum "$out/.config" "$out/arch/arm64/boot/Image" > "$scratch/base.sha256"
mount --bind "$out" "$scratch/lower"
mount -o remount,bind,ro "$scratch/lower"
mount -t overlay overlay -o "lowerdir=$scratch/lower,upperdir=$scratch/upper,workdir=$scratch/work" "$out"

modules=$scratch/modules
cp "$here/pmic-fixture.c" "$modules/"
printf 'obj-m := salami-torch-pmic.o\nsalami-torch-pmic-y := pmic-fixture.o\n' > "$modules/Makefile"
if [[ $mode == packaged ]]; then
    release=$(< "$out/include/config/kernel.release")
    prefix=./lib/modules/$release/kernel/drivers/leds
    flash_modules=("$prefix/led-class-flash.ko" "$prefix/flash/leds-qcom-flash.ko")
    dpkg-deb --fsys-tarfile "$base/kernel-package/linux-image-$release.deb" | \
        tar -x -C "$scratch" -- "${flash_modules[@]}"
    for module in "${flash_modules[@]}"; do
        install -m 644 "$scratch/$module" "$scratch/fixture/"
    done
else
    cp "$kernel/drivers/leds/flash/leds-qcom-flash.c" "$kernel/drivers/leds/led-class-flash.c" "$modules/"
    if [[ $mode == patched ]]; then
        patch --batch --fuzz=0 -d "$modules" -p4 < "$repo/patches/salami-torch-enable-rollback.patch"
    fi
    printf 'obj-m += led-class-flash.o leds-qcom-flash.o\n' >> "$modules/Makefile"
    make -s -C "$kernel" O="$out" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- LOCALVERSION= modules_prepare
    if [[ ! -s $out/Module.symvers ]]; then
        install -m 644 "$out/vmlinux.symvers" "$out/Module.symvers"
    fi
fi
make -s -C "$kernel" O="$out" M="$modules" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- LOCALVERSION= modules
install -m 644 "$modules/"*.ko "$scratch/fixture/"
install -m 755 "$here/pmic-guest.sh" "$scratch/fixture/"
truncate -s 16M "$scratch/fixture.img"
mke2fs -q -t ext4 -F -O '^has_journal' -d "$scratch/fixture" "$scratch/fixture.img"

python3 - "$out/arch/arm64/boot/Image" "$scratch" "$here/qemu-pmic-$mode.log" "$boot_image" <<'PY'
import os
from pathlib import Path
import select
import struct
import subprocess
import sys
import time

image, scratch, trace = map(Path, sys.argv[1:4])
abi_kernel = scratch / 'Image-abi'
old = b'rdinit=/init loglevel=7 panic=10 oops=panic msm.separate_gpu_kms=1\0'
new = b'rdinit=/bin/sh console=ttyAMA0 loglevel=7 panic=10 oops=panic\0'
content = image.read_bytes()
if sys.argv[4]:
    with Path(sys.argv[4]).open('rb') as boot:
        header = boot.read(4096)
        assert header.startswith(b'ANDROID!')
        size, = struct.unpack_from('<I', header, 8)
        assert size > len(content) and boot.read(len(content)) == content
    print('Packaged Android boot kernel matches the QEMU kernel before selecting the test shell')
assert content.count(old) == 4 and len(new) <= len(old)
abi_kernel.write_bytes(content.replace(old, new.ljust(len(old), b'\0')))
command = [
    'qemu-system-aarch64', '-machine', 'virt', '-cpu', 'cortex-a72', '-m', '768', '-smp', '2',
    '-kernel', str(abi_kernel), '-nographic', '-serial', 'stdio', '-monitor', 'none', '-nic', 'none',
    '-no-reboot', '-device', 'qemu-xhci,id=xhci', '-drive',
    f'if=none,id=testusb,format=raw,readonly=on,file={scratch / "fixture.img"}',
    '-device', 'usb-storage,bus=xhci.0,drive=testusb',
]
guest = (
    b'/bin/busybox --install -s /bin; '
    b'mount -t proc proc /proc && mount -t sysfs sysfs /sys && mount -t devtmpfs devtmpfs /dev '
    b'|| /bin/busybox poweroff -f; '
    b'for n in 1 2 3 4 5 6 7 8 9 10 11 12; do [ ! -b /dev/sda ] || break; sleep 1; done; '
    b'mkdir -p /fixture && mount -t ext4 -o ro,noload /dev/sda /fixture '
    b'&& exec /bin/sh /fixture/pmic-guest.sh; /bin/busybox poweroff -f\n'
)
deadline = time.monotonic() + 150
with trace.open('wb') as log, subprocess.Popen(command, stdin=subprocess.PIPE,
                                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT) as vm:
    output = b''
    sent = False
    try:
        while time.monotonic() < deadline:
            if not select.select([vm.stdout], [], [], max(0, deadline - time.monotonic()))[0]:
                break
            data = os.read(vm.stdout.fileno(), 65536)
            if not data:
                break
            log.write(data)
            log.flush()
            output += data
            if not sent and b'Run /bin/sh as init process' in output:
                vm.stdin.write(guest)
                vm.stdin.flush()
                sent = True
        assert vm.wait(timeout=5) == 0 and b'Power down' in output, f'Guest did not shut down: {trace}'
    finally:
        if vm.poll() is None:
            vm.kill()
PY
log=$here/qemu-pmic-$mode.log
grep -aE 'low-torch|Injected flash fault|rejected-enable expected|recovery|SALAMI_TORCH_PMIC_QEMU_|Power down' "$log"
if [[ $mode == baseline ]]; then
    grep -aFq 'observed "module=80 channels=00 resolution=03 target=00/00 timer=00/00 rejected=1"' "$log"
    grep -aFq 'SALAMI_TORCH_PMIC_QEMU_FAIL stage=rejected-enable' "$log"
else
    grep -aFq SALAMI_TORCH_PMIC_QEMU_PASS "$log"
fi
sha256sum -c "$scratch/base.sha256"
