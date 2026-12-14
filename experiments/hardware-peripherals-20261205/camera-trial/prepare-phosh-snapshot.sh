#!/bin/bash
set -euo pipefail

base=$1
scratch=$2
root=$3
here=$(cd -- "$(dirname -- "$0")" && pwd)
config=$here/../../../config
out=$base/kernel-build
modules=$scratch/camera-modules
mkdir "$modules"
for directory in drivers/media/test-drivers/vimc drivers/media/common/v4l2-tpg; do
    cp -a "$base/kernel/$directory" "$modules/"
done
printf 'obj-m += v4l2-tpg/ vimc/\n' > "$modules/Makefile"
sed -i 's/obj-$(CONFIG_VIDEO_VIMC)/obj-m/' "$modules/vimc/Makefile"
sed -i 's/obj-$(CONFIG_VIDEO_V4L2_TPG)/obj-m/' "$modules/v4l2-tpg/Makefile"
make -s -C "$base/kernel" O="$out" M="$modules" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- modules
release=$(cat "$out/include/config/kernel.release")
target=$root/usr/lib/modules/$release/extra
install -d "$target"
install -m 644 "$modules/vimc/vimc.ko" "$modules/v4l2-tpg/v4l2-tpg.ko" "$target/"
depmod -b "$root" "$release"

(cd "$here/ubuntu-packages" && sha256sum -c SHA256SUMS)
for package in "$here/ubuntu-packages/"*.deb; do
    dpkg-deb -x "$package" "$root"
done
install -m 644 "$config/70-salami-camera.rules" "$root/usr/lib/udev/rules.d/"
install -m 644 "$here/verify-phosh-snapshot.py" "$root/fixture/"
