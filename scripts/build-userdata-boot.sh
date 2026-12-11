#!/usr/bin/env bash
# Package a Phosh kernel for the verified PHB110 userdata layout.
set -euo pipefail
umask 077

if (( $# != 4 )); then
    echo 'Usage: build-userdata-boot.sh PHOSH_BUILD UFS_LAYOUT INSTALLED_BUILD_ID NEW_OUTPUT' >&2
    exit 2
fi
project=$(cd -- "$(dirname -- "$0")/.." && pwd)
work=$(realpath -e -- "$1")/work
layout=$(realpath -e -- "$2")
build_id=$3
out=$(realpath -m -- "$4")
if [[ ! $build_id =~ ^phb110-ubuntu-userdata-[0-9]{8}T[0-9]{6}Z$ ||
      -e $out || -L $out || $work$layout$out$project == *[!a-zA-Z0-9_./+-]* ]]; then
    echo 'Expected the installed PHB110 build ID and space-free paths, with a new output directory.' >&2
    exit 2
fi
awk 'NF != 9 || $1 != NR-1 {exit 1} END {if (NR != 6) exit 1}' "$layout"

obj=$work/kernel-build
release=$(<"$obj/include/config/kernel.release")
package=linux-image-$release.deb
[[ $release == 7.3.5-salami-phosh-adsp-rpmh-trial ]]
(cd "$work/kernel-package" && sha256sum --strict --quiet -c SHA256SUMS)
for option in CONFIG_INITRAMFS_FORCE=y CONFIG_SM_DISPCC_8550=m CONFIG_SM_GPUCC_8550=m; do
    grep -Fxq "$option" "$obj/.config"
done

scratch=$(mktemp -d "$(dirname -- "$out")/userdata-boot.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
printf '%s\n' "$build_id" > "$scratch/build-id.txt"
aarch64-linux-gnu-gcc -static -Os -s "$project/scripts/initramfs/reboot-fastboot.c" -o "$scratch/salami-fastboot"
aarch64-linux-gnu-strip --strip-unneeded -o "$scratch/phy-qcom-qmp-ufs.ko" \
    "$obj/drivers/phy/qualcomm/phy-qcom-qmp-ufs.ko"
awk -v init="$project/scripts/initramfs/ufs-trial-init.sh" -v id="$scratch/build-id.txt" '
    $1 == "file" && $2 == "/init" { $3 = init; ++i }
    $1 == "file" && $2 == "/etc/build-id" { $3 = id; ++b }
    $1 == "file" && ($2 == "/etc/root-partlabel" || $2 == "/bin/overlay.ko") { next }
    { print }
    END { if (i != 1 || b != 1) exit 1 }
' "$work/initramfs/rootfs.list" > "$scratch/userdata.list"
{
    printf 'file /etc/ufs-layout %s 0644 0 0\n' "$layout"
    printf 'file /bin/phy-qcom-qmp-ufs.ko %s 0644 0 0\n' "$scratch/phy-qcom-qmp-ufs.ko"
    printf 'file /bin/salami-fastboot %s 0755 0 0\n' "$scratch/salami-fastboot"
    printf 'file /bin/userdata-root %s 0755 0 0\n' "$project/scripts/initramfs/userdata-root.sh"
} >> "$scratch/userdata.list"
"$work/initramfs/gen_init_cpio" "$scratch/userdata.list" > "$scratch/userdata.cpio"

cp -a --reflink=auto "$obj" "$scratch/obj"
export CROSS_COMPILE=aarch64-linux-gnu-
make -C "$work/kernel" O="$scratch/obj" ARCH=arm64 LOCALVERSION= \
    CONFIG_INITRAMFS_SOURCE="$scratch/userdata.cpio" -j"$(nproc)" Image qcom/sm8550-oneplus-salami.dtb
grep -Fq "$scratch/userdata.cpio" "$scratch/obj/usr/.initramfs_inc_data.cmd"
cmp "$obj/Module.symvers" "$scratch/obj/Module.symvers"
cmp "$obj/arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dtb" \
    "$scratch/obj/arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dtb"
cat "$scratch/obj/arch/arm64/boot/Image" "$scratch/obj/arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dtb" \
    > "$scratch/obj/Image-dtb"
SALAMI_BOOT_ONLY=1 MKBOOTIMG="$work/mkbootimg/mkbootimg.py" AVBTOOL="$work/avb/avbtool.py" \
    sh "$work/reference/tools/package-kernel.sh" "$work/kernel" "$scratch/obj" "$scratch/packed" userdata
[[ $(stat -c %s "$scratch/packed/boot.img") == 201326592 ]]
[[ $(<"$scratch/packed/kernel-release.txt") == "$release" ]]
grep -Fq 'boot: Successfully verified' "$scratch/packed/evidence/avb.txt"

mkdir -m 700 "$scratch/artifacts"
cp "$scratch/packed/boot.img" "$scratch/artifacts/boot-userdata.img"
cp "$scratch/packed/evidence/avb.txt" "$scratch/artifacts/avb-userdata.txt"
cp "$scratch/packed/kernel.config" "$scratch/packed/kernel-release.txt" "$scratch/build-id.txt" \
    "$work/kernel-package/$package" "$scratch/artifacts/"
(cd "$scratch/artifacts" && sha256sum -- * > SHA256SUMS && sha256sum --strict --quiet -c SHA256SUMS)
mv -T "$scratch/artifacts" "$out"
echo "Built $out"
