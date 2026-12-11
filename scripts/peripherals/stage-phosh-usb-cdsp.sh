#!/usr/bin/env bash
set -euo pipefail
repo=$1 input=$2 work=$3 scratch=$4 root=$5 output=$6
bundle=cdsp-fastrpc-runtime-bundle.tar.gz
source_dir=$scratch/cdsp-bundle
firmware=$source_dir/cdsp-firmware
manifest=$firmware/CDSP-SHA256SUMS
original=$work/initramfs/firstboot.cpio
updated=$scratch/firstboot-with-cdsp.cpio

(cd "$input"; sha256sum -c --strict "$bundle.sha256")
mkdir "$source_dir"
tar -xzf "$input/$bundle" -C "$source_dir"
(cd "$source_dir"; sha256sum -c --strict SHA256SUMS)
bash "$repo/scripts/pack-salami-cdsp-initramfs.sh" "$firmware" "$original" "$updated"

while read -r _checksum name; do
    install -D -m 644 "$firmware/$name" "$root/usr/lib/firmware/$name"
done < "$manifest"
(cd "$root/usr/lib/firmware"; sha256sum -c --strict --quiet "$manifest")

mount --bind "$updated" "$original"
make -s -C "$work/kernel" O="$work/kernel-build" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- LOCALVERSION= -j6 Image
gzip -dc "$work/kernel-build/usr/initramfs_inc_data" | cmp - "$updated"
cp "$work/kernel-build/arch/arm64/boot/Image" "$scratch/Image-cdsp"
cp "$manifest" "$firmware/CDSP-SOURCE.txt" "$output/"
