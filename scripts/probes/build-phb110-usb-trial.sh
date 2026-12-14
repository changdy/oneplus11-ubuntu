#!/bin/bash
# Reproduce the temporary comparison module for the Dec 13 installed kernel.
# Offline only. The input pair must be the original, already built kernel.
set -euo pipefail
umask 077
export LC_ALL=C
if [[ $# != 3 ]]; then
    echo "Usage: $0 KERNEL_SRC KERNEL_BUILD NEW_OUTPUT" >&2
    exit 2
fi
here=$(cd -- "$(dirname -- "$0")" && pwd)
kernel=$(realpath -e -- "$1")
obj=$(realpath -e -- "$2")
(
    cd "$obj"
    sha256sum --strict -c - <<'EXPECTED'
642194e76141b0d49d696bd4f4acef56718d575f36fdf14d2edb83bfa4e03349  .config
13129c224b44c36da990d51ea29ad0d63ab640b6e14620888dc1872c7c1625dd  Module.symvers
EXPECTED
    aarch64-linux-gnu-readelf -n vmlinux | grep -F 'Build ID: c7c97fc62e18c2abb235c05b93caec2338e9ca55'
)
mkdir -- "$3"
out=$(realpath -e -- "$3")
cd "$out"
cp "$here"/{phb110_usb_trial.c,phb110-usb-tune.h,test-phb110-usb-tune.c} .
gcc -Wall -Werror -O2 test-phb110-usb-tune.c -o test-fields
./test-fields
echo 'obj-m := phb110_usb_trial.o' > Makefile
make -C "$kernel" O="$obj" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- \
    LOCALVERSION= M="$out" modules
aarch64-linux-gnu-strip --strip-debug phb110_usb_trial.ko
modinfo -F vermagic phb110_usb_trial.ko
# The linker hashes the build path before the debug sections are stripped.
# Compare a separate copy without that note. Preserve the actual module.
aarch64-linux-gnu-objcopy --remove-section=.note.gnu.build-id \
    phb110_usb_trial.ko comparison.bin
sha256sum --strict -c - <<'EXPECTED'
3b3015288674010e917b0da6a61d734615aa0f7a9f0a7d687173a75e4278b923  comparison.bin
EXPECTED
sha256sum phb110_usb_trial.ko | tee SHA256SUMS
