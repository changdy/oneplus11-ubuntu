#!/bin/bash
set -euo pipefail
umask 077
repo=$(cd -- "$(dirname -- "$0")/../../.." && pwd)
src=$repo/scripts/probes
base=/opt/salami-build/boot-repro-20261213/base1/work
image=/opt/salami-build/boot-repro-20261213/rebuild1
work=/opt/salami-build/phosh-hardened-mdss-icc-modclk-20261210/work
out=$PWD/$1
mkdir "$out" "$out/kernel" "$out/kernel-build" "$out/mod"
cd "$out"
cp "$src"/{phb110_usb_trial.c,phb110-usb-tune.h,test-phb110-usb-tune.c} mod/
gcc -Wall -Werror -O2 mod/test-phb110-usb-tune.c -o test-fields
./test-fields
echo "obj-m := phb110_usb_trial.o" > mod/Makefile
mount --bind "$out" "$work"
for d in kernel kernel-build; do
 mount -t overlay overlay -o "ro,lowerdir=$image/image-$d-upper:$base/$d" "$work/$d"
done
cd "$work/kernel-build"
sha256sum .config Module.symvers
aarch64-linux-gnu-readelf -n vmlinux | grep 'c7c97fc62e18c2abb235c05b93caec2338e9ca55'
cmp .config "$repo/build/mm-recovery-20261213/mm1/kernel.config"
cmp Module.symvers "$repo/build/mm-recovery-20261213/mm1/Module.symvers"
make -C "$work/kernel" O="$work/kernel-build" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- LOCALVERSION= M="$out/mod" modules
cd "$out/mod"
aarch64-linux-gnu-strip --strip-debug phb110_usb_trial.ko
modinfo phb110_usb_trial.ko | head -15
sha256sum phb110_usb_trial.ko
