#!/usr/bin/env bash
set -euo pipefail
if [[ $# != 3 || $EUID != 0 ]]; then
    printf 'Usage (as root): %s PHOSH_BUILD_DIRECTORY INPUT_DIRECTORY NEW_OUTPUT_DIRECTORY\n' "$0" >&2
    exit 2
fi

here=$(cd -- "$(dirname -- "$0")" && pwd)
base=$(realpath -e -- "$1")
input=$(realpath -e -- "$2")
record=$(realpath -m -s -- "$3")
[[ ! -e $record && ! -L $record ]] || { echo "Output already exists: $record" >&2; exit 2; }
exec unshare --mount --propagation private bash -s -- "$here" "$base" "$input" "$record" <<'BUILD'
set -euo pipefail
here=$1 base=$2 input=$3 record=$4
repo=$(realpath -e "$here/../..")
work=$base/work
mode=${SALAMI_PHOSH_PERIPHERALS:-combined-cdsp-ndef}
dt_mode=$mode
case "$mode" in
    hall) feature=hall; dtb=salami-hall-phosh ;;
    combined) feature=hall-nfc; dtb=salami-peripherals-trial ;;
    combined-cdsp) feature=hall-nfc-cdsp; dtb=salami-peripherals-trial; dt_mode=combined ;;
    combined-cdsp-ndef) feature=hall-nfc-cdsp-ndef; dtb=salami-peripherals-trial; dt_mode=combined ;;
    *) exit 2 ;;
esac
scratch=$(mktemp -d -- "$(dirname -- "$record")/.$feature-phosh-usb.XXXXXXXX")
printf 'Build directory: %s\n' "$scratch"
mkdir -p "$scratch"/{work,artifacts,verify,root}
output=$scratch/artifacts
root=$scratch/root
release=$(cat "$work/kernel-build/include/config/kernel.release")
package=linux-image-$release
stock_deb=$base/artifacts/$package.deb
modules=$input/modules
stamp=$(date -u +%Y%m%dT%H%M%SZ)

bash "$here/build-peripheral-dtb.sh" "$work" "$scratch/dtbs" "$dt_mode" > "$scratch/dtb.log"
(cd "$scratch/dtbs"; sha256sum -c "$dtb.sha256")
(cd "$modules"; sha256sum -c --quiet SHA256SUMS)
overlay() {
    local input=$1 layers=$2 target=$3
    mkdir -p "$layers"/{lower,upper,work}
    mount --bind "$input" "$layers/lower"
    mount -o remount,bind,ro "$layers/lower"
    mount -t overlay overlay -o "lowerdir=$layers/lower,upperdir=$layers/upper,workdir=$layers/work" "$target"
}
for entry in kernel kernel-build; do
    overlay "$work/$entry" "$scratch/layers/$entry" "$work/$entry"
done
overlay "$work/rootfs" "$scratch/layers/rootfs" "$root"

kernel_image=$work/kernel-build/arch/arm64/boot/Image
cdsp_manifests=()
if [[ $mode == combined-cdsp* ]]; then
    bash "$here/stage-phosh-usb-cdsp.sh" "$repo" "$input" "$work" "$scratch" "$root" "$output"
    kernel_image=$scratch/Image-cdsp
    cdsp_manifests=(CDSP-SHA256SUMS CDSP-SOURCE.txt)
fi
cat "$kernel_image" "$scratch/dtbs/$dtb.dtb" > "$work/kernel-build/Image-dtb"
export MKBOOTIMG="$work/mkbootimg/mkbootimg.py" AVBTOOL="$work/avb/avbtool.py" SALAMI_BOOT_ONLY=1
sh "$work/reference/tools/package-kernel.sh" "$work/kernel" "$work/kernel-build" "$scratch/package" "$feature-$stamp"
test "$(cat "$scratch/package/kernel-release.txt")" = "$release"
cp "$scratch/package/boot.img" "$output/boot-phosh-usb.img"
cp "$scratch/package/evidence/avb.txt" "$output/avb.txt"
cp "$scratch/package/kernel.config" "$output/kernel.config"
cp "$scratch/dtbs/$dtb.dtb" "$output/"

dpkg-deb --raw-extract "$stock_deb" "$scratch/deb"
version=$(dpkg-deb -f "$stock_deb" Version)+$feature$stamp
sed -i "s/^Version:.*/Version: $version/" "$scratch/deb/DEBIAN/control"
cp "$output/boot-phosh-usb.img" "$scratch/deb/boot/boot.img-$release"
if [[ $mode != hall ]]; then
    for module in nxp-nci nxp-nci_i2c; do
        [[ $(modinfo -F vermagic "$modules/$module.ko") == "$release "* ]]
        install -D -m 644 "$modules/$module.ko" "$scratch/deb/lib/modules/$release/updates/salami-nfc/$module.ko"
    done
fi
dpkg-deb -Zxz -z3 --build "$scratch/deb" "$output/$package.deb"
install -D -m 644 "$output/$package.deb" "$root/tmp/$package.deb"
chroot "$root" dpkg --install "/tmp/$package.deb"
rm -- "$root/tmp/$package.deb"
test "$(chroot "$root" dpkg-query -W -f='${Version}' "$package")" = "$version"
cmp "$root/boot/boot.img-$release" "$output/boot-phosh-usb.img"
sh "$repo/scripts/stage-salami-hall-slider.sh" "$root" "$release" "$modules"
systemctl --root "$root" is-enabled salami-hall-slider.service
sha256sum "$root/usr/lib/salami/hall-slider/"*.ko
if [[ $mode != hall ]]; then
    nfc=nfc-identify-technologies-runtime-bundle.tar.gz
    (cd "$input"; sha256sum -c --strict "$nfc.sha256")
    mkdir "$scratch/nfc-user"
    tar -xzf "$input/$nfc" -C "$scratch/nfc-user" ./nfc-identify ./SHA256SUMS
    (cd "$scratch/nfc-user"; awk '$2=="./nfc-identify"' SHA256SUMS | sha256sum -c --strict)
    install -D -m 755 "$scratch/nfc-user/nfc-identify" "$root/usr/local/bin/salami-nfc-identify"
    chroot "$root" /lib/ld-linux-aarch64.so.1 --list /usr/local/bin/salami-nfc-identify
    depmod -b "$root" "$release"
    modprobe -d "$root" -S "$release" --show-depends nxp_nci_i2c |
        grep -F "/updates/salami-nfc/nxp-nci_i2c.ko"
fi
if [[ $mode == combined-cdsp-ndef ]]; then
    bash "$here/stage-phosh-usb-nfc-reader.sh" "$repo" "$input" "$root" "$scratch"
fi

cp "$base/artifacts/ADSP-SHA256SUMS" "$output/"
cp "$base/artifacts/SOURCES.txt" "$output/"
printf '\nperipheral-boot-base=%s\nperipheral-dtb-sha256=%s\nperipheral-kernel-package-version=%s\n' \
    "$(cat "$base/artifacts/build-id.txt")" "$(sha256sum "$output/$dtb.dtb" | cut -d ' ' -f 1)" "$version" \
    >> "$output/SOURCES.txt"
printf '%s\n' "phosh-$feature-usb-$stamp" > "$output/build-id.txt"
chroot "$root" dpkg-query -W -f='${Package}\t${Version}\n' > "$output/packages.tsv"
tar --xattrs --xattrs-include='*' --acls --numeric-owner -cpf - -C "$root" . | \
    xz -T4 -3 > "$output/rootfs.tar.xz"
(cd "$output"; sha256sum boot-phosh-usb.img rootfs.tar.xz "$package.deb" "$dtb.dtb" \
    kernel.config build-id.txt SOURCES.txt packages.tsv ADSP-SHA256SUMS "${cdsp_manifests[@]}" > SHA256SUMS; sha256sum -c SHA256SUMS)

bash "$here/verify-hall-phosh-usb.sh" "$work/kernel-build" "$scratch" "$dtb" "$kernel_image" </dev/null
cp -a "$scratch/verify" "$output/"
mv -nT -- "$output" "$record"
[[ ! -e $output ]] || { echo "Output was created concurrently: $record" >&2; exit 1; }
BUILD
