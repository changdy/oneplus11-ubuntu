#!/usr/bin/env bash
set -euo pipefail
repo=$(cd -- "$(dirname -- "$0")/../.." && pwd)
base=$1
scratch=$2
dtb=$3
kernel_image=$4
output=$scratch/artifacts
layout=$scratch/work/kernel-build

if [[ -L $layout ]]; then rm -- "$layout"; fi
mkdir -p "$layout/arch/arm64/boot/dts/qcom" "$layout/scripts" "$layout/include/config"
ln -sfn "$kernel_image" "$layout/arch/arm64/boot/Image"
ln -sfn "$base/scripts/dtc" "$layout/scripts/dtc"
ln -sfn "$base/include/config/kernel.release" "$layout/include/config/kernel.release"
install -m 644 "$output/$dtb.dtb" "$layout/arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dtb"
if [[ -f $output/CDSP-SHA256SUMS ]]; then
    initramfs=$scratch/layers/kernel-build/upper/usr/initramfs_inc_data
    gzip -dc "$initramfs" | cmp - "$scratch/firstboot-with-cdsp.cpio"
    python3 - "$output/boot-phosh-usb.img" "$kernel_image" "$output/$dtb.dtb" \
        "$initramfs" <<'PY' | tee "$scratch/verify/cdsp-firmware.txt"
from pathlib import Path
from struct import unpack_from
from sys import argv

boot, image, dtb, initramfs = (Path(path).read_bytes() for path in argv[1:])
if boot[:8] != b"ANDROID!" or unpack_from("<I", boot, 40)[0] != 4:
    raise SystemExit("Expected an Android v4 boot image")
kernel_size = unpack_from("<I", boot, 8)[0]
if boot[4096:4096 + kernel_size] != image + dtb:
    raise SystemExit("Packed boot kernel or appended device tree differs from its build input")
if initramfs not in image:
    raise SystemExit("Compiled initramfs is missing from the packed boot kernel")
print("Android v4 boot payload contains the verified kernel, initramfs and Salami DTB")
PY
    firmware_check=$scratch/cdsp-rootfs-check
    mkdir -p "$firmware_check"
    awk '{print "./usr/lib/firmware/" $2}' "$output/CDSP-SHA256SUMS" > "$firmware_check/list"
    tar -xJf "$output/rootfs.tar.xz" -C "$firmware_check" -T "$firmware_check/list"
    (cd "$firmware_check/usr/lib/firmware"; sha256sum -c --strict "$output/CDSP-SHA256SUMS") |
        tee -a "$scratch/verify/cdsp-firmware.txt"
fi
bash "$repo/scripts/verify-phosh.sh" "$scratch" "$scratch/verify"
