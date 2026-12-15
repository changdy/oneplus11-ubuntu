#!/usr/bin/env bash
# Offline temporary boot. Stock, guard and USB builds are immutable lower layers.
set -euo pipefail
umask 077
[[ $# == 6 && $EUID == 0 ]] || {
    echo "Usage: $0 BASE GUARD USB VOICE_INPUTS INSTALLED_DEBS NEW_OUTPUT" >&2
    exit 2
}
repo=$(cd "$(dirname "$0")/../.." && pwd)
base=$(realpath -e "$1")
guard=$(realpath -e "$2")
usb=$(realpath -e "$3")
voice=$(realpath -e "$4")
archive=$(realpath -e "$5")
out=$(realpath -m "$6")
work=/opt/salami-build/phosh-hardened-mdss-icc-modclk-20261210/work
for path in "$repo" "$base" "$guard" "$usb" "$voice" "$archive" "$out"; do
    [[ $path != "$work"* && $path != /tmp/* && $path != *[,:]* ]]
done
for path in "$base" "$guard" "$usb" "$voice" "$archive"; do [[ $out != "$path"* ]]; done
cd "$repo"
export LC_ALL=C TZ=Asia/Shanghai PYTHONDONTWRITEBYTECODE=1 SOURCE_DATE_EPOCH=1797292800
export ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-
(cd "$usb"; echo 'dad1a116f95d19e3ae10fd4b0dcf0a38554cbfc24a881834fea0ff0bdd9a6835  SHA256SUMS' | sha256sum -c -)
(cd "$voice"
 sha256sum --strict --quiet -c SHA256SUMS
 echo '2d76a3813e222250539be010031684c68205fe34abeef8af27cd16c0a23aa9b7  format/salami-voice-format.ko' | sha256sum -c -)
sha256sum --strict --quiet -c "$voice/inputs.sha256"
(cd "$guard"; echo '150bb71216ae0cf533a55db1f98c6703f35b08fb3425773e3fbca38ea89d844c  SHA256SUMS' | sha256sum -c -
 sha256sum --strict -c - <<'SUMS'
8d6fac990f2d73766fd60f74fcd506ed9783f8c1752ed61fe19a8e07263ec48a  tools/package-kernel.sh
37d84b3d162e0bc62e36c1f4e1c63c85ea0caa9f29be023eb2f8efe006ad948c  tools/mkbootimg/mkbootimg.py
14dc8d6ec533f551ec05ffd9a986ced0fd1290a201f62c91dad329dd51dfe3ed  tools/avb/avbtool.py
SUMS
)
for dir in "$guard" "$usb"; do
    (cd "$dir"; sha256sum --strict --quiet -c SHA256SUMS)
    sha256sum --strict --quiet -c "$dir/inputs.sha256"
done
(cd "$base/work/kernel-build"
 echo '13129c224b44c36da990d51ea29ad0d63ab640b6e14620888dc1872c7c1625dd  Module.symvers' | sha256sum -c -)
grep -Fxq "CONFIG_CC_VERSION_TEXT=\"$(aarch64-linux-gnu-gcc --version | sed -n '1p')\"" "$usb/guard-trial/kernel.config"
mkdir "$out"
mkdir "$out"/{tmp,view,modules}
mkdir "$out/view"/{kernel,kernel-build,initramfs}
cp "$usb"/modules/*.ko "$out/modules"
cp "$usb/usb-gadget" "$out"
py=$repo/scripts/peripherals/phb110-voice-pair.py
(sha256sum scripts/{peripherals/{build-phb110-usb-voice.sh,phb110-voice-pair.py,prepare-phb110-voice.sh,package-phb110-voice.sh,package-voice-handoff.sh},initramfs/usb-voice-stage.sh}
 cat "$guard/inputs.sha256" "$usb/inputs.sha256" "$voice/inputs.sha256" "$voice/modules/inputs.sha256" "$voice/uplink/inputs.sha256"
) > "$out/inputs.sha256"
python3 "$py" stage "$usb" "$voice" "$archive" "$out"
python3 "$py" pair "$out" usb "$usb/kernel.notes"
unshare --mount --propagation private bash -euo pipefail -s -- \
    "$work" "$base" "$guard" "$usb" "$voice" "$out" "$py" <<'BUILD'
work=$1 base=$2 guard=$3 usb=$4 voice=$5 out=$6 py=$7
mount --bind "$out/view" "$work"
mount --bind "$base/work/initramfs" "$work/initramfs"
mount -o remount,bind,ro "$work/initramfs"
mount --bind "$out/tmp" /tmp
for name in kernel kernel-build; do
    mkdir "$out/$name-"{upper,work}
    mount -t overlay overlay \
      -o "lowerdir=$usb/$name-upper:$guard/image-$name-upper:$base/work/$name,upperdir=$out/$name-upper,workdir=$out/$name-work" "$work/$name"
done
src=$work/kernel
obj=/tmp/salami-userdata-boot.CFPRLg/obj
mkdir -p "$obj"
mount --move "$work/kernel-build" "$obj"
[[ $(git -C "$src" rev-parse HEAD^{tree}) == 96b2b129a6d82954c843d89fb82fee214516cb0b ]]
git -C "$src" diff --binary HEAD -- drivers/phy drivers/usb | cmp - "$usb/usb-recovery.patch"
git -C "$src" diff --binary --abbrev=9 HEAD -- . ':!drivers/phy' ':!drivers/usb' | cmp - "$guard/kernel.patch"
cmp "$obj/arch/arm64/boot/Image" "$usb/kernel-build-upper/arch/arm64/boot/Image"
cat "$obj/arch/arm64/boot/Image" "$usb/salami.dtb" | cmp - "$usb/guard-trial/Image"
cmp "$usb/guard-trial/kernel.config" "$obj/.config"
install -m 0400 "$out/guard.cpio" "${obj%/*}/userdata.cpio"
grep -Fxq 'CONFIG_ARM64_FDT_HANDOFF=y' "$obj/.config"
grep -Fxq 'CONFIG_BUILTIN_DTB_NAME="qcom/sm8550-oneplus-salami"' "$obj/.config"
python3 "$py" reserve "$src/arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dts"
export KBUILD_BUILD_USER=root KBUILD_BUILD_VERSION=4 KBUILD_BUILD_TIMESTAMP='Thu Dec 10 14:33:41 CST 2026'
KBUILD_BUILD_HOST=$(cat "$base/build-host")
[[ $KBUILD_BUILD_HOST =~ ^[a-zA-Z0-9.-]+$ ]]
export KBUILD_BUILD_HOST
printf '%s\n' 'init/utsversion-tmp.h: private KBUILD_BUILD_VERSION :=' \
    'init/utsversion-tmp.h: private KBUILD_BUILD_TIMESTAMP :=' > "$out/weak.mk"
# Image already builds the embedded DTB. A second parallel DTB goal can
# truncate the same preprocessed DTS while the first dtc is reading it.
grep -Fxq CONFIG_GENERIC_BUILTIN_DTB=y "$obj/.config"
MAKEFILES="$out/weak.mk" make -s -C "$src" O="$obj" LOCALVERSION= -j"${JOBS:-6}" Image
gzip -dc "$obj/usr/initramfs_inc_data" | cmp - "$out/guard.cpio"
cmp "$usb/guard-trial/kernel.config" "$obj/.config"
for table in "$base/work/kernel-build/Module.symvers" "$voice/modules/Module.symvers"; do
    awk '$3=="vmlinux"' "$table" | cmp - "$obj/vmlinux.symvers"
done
cp "$obj/vmlinux.symvers" "$out/"
aarch64-linux-gnu-objcopy --dump-section .notes="$out/kernel.notes" "$obj/vmlinux" "$out/tmp/vmlinux-copy"
python3 "$py" pair "$out" combined "$out/kernel.notes"
python3 "$py" finish "$obj/scripts/dtc" "$usb/salami.dtb" "$obj" "$out"
export MKBOOTIMG=$guard/tools/mkbootimg/mkbootimg.py AVBTOOL=$guard/tools/avb/avbtool.py
SALAMI_BOOT_ONLY=1 sh "$guard/tools/package-kernel.sh" "$src" "$obj" "$out/guard-trial" usb-voice
grep -Fq 'boot: Successfully verified' "$out/guard-trial/evidence/avb.txt"
[[ $(stat -c %s "$out/guard-trial/boot.img") == 201326592 ]]
BUILD
sha256sum --strict --quiet -c "$out/inputs.sha256"
(cd "$out"; sha256sum inputs.sha256 installed.sha256 guard.cpio guard-handoff usb-gadget salami.dtb \
    kernel.notes vmlinux.symvers modules/*.ko {usb,combined}/{SHA256SUMS,pair,runtime.sha256,*.deb} \
    guard-trial/{boot.img,kernel.config,Image} > SHA256SUMS
 grep -E '(boot.img|kernel.notes)$' SHA256SUMS)
echo "Built an isolated USB/voice trial. No device operations."
