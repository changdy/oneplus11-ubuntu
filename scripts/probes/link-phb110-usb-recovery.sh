#!/usr/bin/env bash
# Relink only the offline guard candidate, in a private view of its saved build.
# Never replace the guard, installed or F1.1 artifacts. No device operations.
set -euo pipefail
umask 077
[[ $# == 3 && $EUID == 0 ]] || { echo 'Usage: link-phb110-usb-recovery.sh BASE GUARD_BUILD NEW_OUTPUT' >&2; exit 2; }
repo=$(cd "$(dirname "$0")/../.." && pwd)
cd "$repo"
base=$(realpath -e "$1")
guard=$(realpath -e "$2")
out=$(realpath -m "$3")
work=/opt/salami-build/phosh-hardened-mdss-icc-modclk-20261210/work
for path in "$repo" "$base" "$guard" "$out"; do
    [[ $path != "$work"* && $path != /tmp/* && $path != *[,:]* ]]
done
[[ $out != "$guard"* && $out != "$base"* ]]
sha256sum --strict --quiet -c "$guard/inputs.sha256"
(cd "$guard"; sha256sum --strict --quiet -c SHA256SUMS
 sha256sum --strict -c - <<'SUMS'
a45fb2252021014ac32046b615aae788dbb70f6f7211bfb37464c1d44dd11a1a  guard-trial/boot.img
5ace25ba0d5d194ed97d67ce2e451f174189577b3bc6dc7f4e4098273f646481  guard.cpio
8d6fac990f2d73766fd60f74fcd506ed9783f8c1752ed61fe19a8e07263ec48a  tools/package-kernel.sh
37d84b3d162e0bc62e36c1f4e1c63c85ea0caa9f29be023eb2f8efe006ad948c  tools/mkbootimg/mkbootimg.py
14dc8d6ec533f551ec05ffd9a986ced0fd1290a201f62c91dad329dd51dfe3ed  tools/avb/avbtool.py
SUMS
)
(cd "$base/work/kernel-build"; sha256sum --strict -c - <<'SUMS'
13129c224b44c36da990d51ea29ad0d63ab640b6e14620888dc1872c7c1625dd  Module.symvers
150f4551fe3f8f3118772d75a348bcd9d00a5c18d18afddc25448b40973524d7  arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dtb
SUMS
)
export LC_ALL=C TZ=Asia/Shanghai ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-
grep -Fxq "CONFIG_CC_VERSION_TEXT=\"$(aarch64-linux-gnu-gcc --version | sed -n '1p')\"" "$guard/guard-trial/kernel.config"
patches=(salami-usb-soft-connect salami-usb-831-device salami-usb-repeater-init-unwind
         salami-usb-role-rollback salami-usb-ncm-flush salami-usb-ncm-retry-order)
mkdir "$out"
mkdir "$out/"{tmp,view,modules}
mkdir "$out/view/"{kernel,kernel-build,initramfs}
cp "$guard/"{guard.cpio,guard-handoff,usb-gadget,salami.dtb} "$out"
cp "$guard"/modules/{msm,qcom-iris}.ko "$out/modules"
(sha256sum scripts/probes/link-phb110-usb-recovery.sh
 for patch in "${patches[@]}"; do sha256sum "patches/$patch.patch"; done) > "$out/inputs.sha256"
unshare --mount --propagation private bash -euo pipefail -s -- "$work" "$base" "$guard" "$out" "$repo" "${patches[@]}" <<'BUILD'
work=$1 base=$2 guard=$3 out=$4 repo=$5
shift 5
mount --bind "$out/view" "$work"
mount --bind "$base/work/initramfs" "$work/initramfs"
mount -o remount,bind,ro "$work/initramfs"
mount --bind "$out/tmp" /tmp
for name in kernel kernel-build; do
    mkdir "$out/$name-"{upper,work}
    mount -t overlay overlay \
        -o "lowerdir=$guard/image-$name-upper:$base/work/$name,upperdir=$out/$name-upper,workdir=$out/$name-work" "$work/$name"
done
src=$work/kernel
obj=/tmp/salami-userdata-boot.CFPRLg/obj
mkdir -p "$obj"
mount --move "$work/kernel-build" "$obj"
cpio=${obj%/*}/userdata.cpio
install -m 0400 "$out/guard.cpio" "$cpio"
cmp "$guard/guard-trial/kernel.config" "$obj/.config"
git -C "$src" diff --binary --abbrev=9 HEAD | cmp - "$guard/kernel.patch"
for patch in "$@"; do git -C "$src" apply "$repo/patches/$patch.patch"; done
git -C "$src" diff --binary HEAD -- drivers/phy drivers/usb > "$out/usb-recovery.patch"
export KBUILD_BUILD_USER=root KBUILD_BUILD_VERSION=4 KBUILD_BUILD_TIMESTAMP='Thu Dec 10 14:33:41 CST 2026'
KBUILD_BUILD_HOST=$(cat "$base/build-host")
[[ $KBUILD_BUILD_HOST =~ ^[a-zA-Z0-9.-]+$ ]]
export KBUILD_BUILD_HOST
printf '%s\n' 'init/utsversion-tmp.h: private KBUILD_BUILD_VERSION :=' \
    'init/utsversion-tmp.h: private KBUILD_BUILD_TIMESTAMP :=' > "$out/weak.mk"
MAKEFILES="$out/weak.mk" make -s -C "$src" O="$obj" LOCALVERSION= -j"${JOBS:-6}" Image qcom/sm8550-oneplus-salami.dtb
gzip -dc "$obj/usr/initramfs_inc_data" | cmp - "$cpio"
cmp "$guard/guard-trial/kernel.config" "$obj/.config"
cmp "$out/salami.dtb" "$obj/arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dtb"
awk '$3 == "vmlinux"' "$base/work/kernel-build/Module.symvers" | cmp - "$obj/vmlinux.symvers"
cat "$obj/arch/arm64/boot/Image" "$out/salami.dtb" > "$obj/Image-dtb"
aarch64-linux-gnu-objcopy --dump-section .notes="$out/kernel.notes" "$obj/vmlinux" "$out/tmp/vmlinux-copy"
export MKBOOTIMG=$guard/tools/mkbootimg/mkbootimg.py AVBTOOL=$guard/tools/avb/avbtool.py PYTHONDONTWRITEBYTECODE=1
SALAMI_BOOT_ONLY=1 sh "$guard/tools/package-kernel.sh" "$src" "$obj" "$out/guard-trial" usb-recovery
grep -Fq 'boot: Successfully verified' "$out/guard-trial/evidence/avb.txt"
BUILD
sha256sum --strict --quiet -c "$out/inputs.sha256"
(cd "$out"; sha256sum inputs.sha256 usb-recovery.patch guard.cpio guard-handoff usb-gadget salami.dtb \
    kernel.notes modules/*.ko guard-trial/{boot.img,kernel.config,Image} > SHA256SUMS
 grep 'boot.img$' SHA256SUMS)
echo "Offline QEMU candidate only, not approved for device use"
