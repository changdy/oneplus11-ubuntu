#!/usr/bin/env bash
# Build only objects for offline tests. No image, device access or module loading.
set -euo pipefail
umask 077
[[ $# == 2 && $EUID == 0 ]] || { echo 'Usage: build-phb110-usb-recovery.sh PHOSH_BUILD NEW_OUTPUT' >&2; exit 2; }
repo=$(cd "$(dirname "$0")/../.." && pwd)
work=$(realpath -e "$1/work")
out=$(realpath -m "$2")
[[ ! -e $out && ! -L $out && $out != "$work"* && $out$work != *[,:]* ]]
[[ $(git -C "$work/kernel" rev-parse HEAD^{tree}) == 96b2b129a6d82954c843d89fb82fee214516cb0b ]]
grep -Fxq "CONFIG_CC_VERSION_TEXT=\"$(LC_ALL=C aarch64-linux-gnu-gcc --version | sed -n '1p')\"" "$work/kernel-build/.config"
mkdir "$out"
sha256sum "$work/kernel-build/.config" "$work/kernel-build/Module.symvers" > "$out/base.sha256"
patches=(salami-usb-831-device salami-usb-repeater-init-unwind salami-usb-role-rollback
         salami-usb-ncm-flush salami-usb-ncm-retry-order)
unshare --mount --propagation private bash -euo pipefail -s -- "$work" "$out" "$repo" "${patches[@]}" <<'TEST'
work=$1 out=$2 repo=$3
shift 3
for name in kernel kernel-build; do
    mkdir "$out/$name-"{upper,work}
    mount -t overlay overlay -o "lowerdir=$work/$name,upperdir=$out/$name-upper,workdir=$out/$name-work" "$work/$name"
done
for patch in "$@"; do
    git -C "$work/kernel" apply "$repo/patches/$patch.patch"
done
targets=(drivers/phy/qualcomm/phy-qcom-eusb2-repeater drivers/phy/phy-snps-eusb2
         drivers/usb/dwc3/core drivers/usb/gadget/function/{f_ncm,u_ether})
make -s -C "$work/kernel" O="$work/kernel-build" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- \
    LOCALVERSION= -j"${JOBS:-4}" "${targets[@]/%/.o}"
sha256sum --quiet --strict -c "$out/base.sha256"
cd "$out"
for f in "${targets[@]}"; do
    test -s "kernel-upper/$f.c"
    aarch64-linux-gnu-readelf -h "kernel-build-upper/$f.o" | grep -q 'Machine:.*AArch64'
    sha256sum "kernel-upper/$f.c" "kernel-build-upper/$f.o" >>SHA256SUMS
    echo "PASS $f.o"
done
TEST
(cd "$repo"; for patch in "${patches[@]}"; do sha256sum "patches/$patch.patch"; done) > "$out/inputs.sha256"
sha256sum --quiet --strict -c "$out/base.sha256"
