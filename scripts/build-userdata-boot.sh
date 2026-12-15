#!/usr/bin/env bash
# Package a Phosh kernel for the verified PHB110 userdata layout.
set -euo pipefail
umask 077

if (( $# != 4 )); then
    echo 'Usage: build-userdata-boot.sh PHOSH_BUILD UFS_LAYOUT INSTALLED_BUILD_ID NEW_OUTPUT' >&2
    echo 'Optional SALAMI_IRIS_UDEV_ROOT points to the inspected Ubuntu root for the one-boot Iris rule.' >&2
    echo 'For mm-boot with installed Iris v3, set SALAMI_MM_IRIS_V3 and SALAMI_MM_DRIVERS together.' >&2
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
scratch=$(mktemp -d "$(dirname -- "$out")/userdata-boot.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
python3 "$project/scripts/make-ufs-trial-layout.py" --normalize "$layout" > "$scratch/ufs-layout"

obj=$work/kernel-build
release=$(<"$obj/include/config/kernel.release")
package=linux-image-$release.deb
[[ $release == 7.3.5-salami-phosh-adsp-rpmh-trial ]]
(cd "$work/kernel-package" && sha256sum --strict --quiet -c SHA256SUMS)
for option in CONFIG_INITRAMFS_FORCE=y CONFIG_SM_DISPCC_8550=m CONFIG_SM_GPUCC_8550=m; do
    grep -Fxq "$option" "$obj/.config"
done

printf '%s\n' "$build_id" > "$scratch/build-id.txt"
handoff="$project/scripts/initramfs/userdata-root.sh"
if [[ -n ${SALAMI_MM_IRIS_V3:-} || -n ${SALAMI_MM_DRIVERS:-} ]]; then
    [[ -z ${SALAMI_IRIS_UDEV_ROOT:-} && -n ${SALAMI_MM_IRIS_V3:-} && -n ${SALAMI_MM_DRIVERS:-} ]] ||
        { echo 'Use the paired MM inputs without SALAMI_IRIS_UDEV_ROOT.' >&2; exit 2; }
    [[ $build_id == phb110-ubuntu-userdata-20261205T050700Z ]]
    # This revision only supports the inspected D module ABI, DTB and driver binaries.
    (cd "$obj" && sha256sum -c --strict - <<'EXPECTED'
13129c224b44c36da990d51ea29ad0d63ab640b6e14620888dc1872c7c1625dd  Module.symvers
150f4551fe3f8f3118772d75a348bcd9d00a5c18d18afddc25448b40973524d7  arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dtb
EXPECTED
    )
    for name in msm.ko qcom-iris.ko; do
        install -m 0400 "$SALAMI_MM_DRIVERS/$name" "$scratch/$name"
    done
    handoff="$scratch/userdata-root.sh"
    python3 "$project/scripts/prepare-salami-mm-boot.py" \
        "$SALAMI_MM_IRIS_V3" "$scratch" "$obj/.config" "$handoff"
    sh -n "$handoff"
elif [[ -n ${SALAMI_IRIS_UDEV_ROOT:-} ]]; then
    # Take the driver from this checked package. The handoff also verifies the
    # actual installed module and vendor files before placing a rule in /run.
    dpkg-deb --fsys-tarfile "$work/kernel-package/$package" |
        tar -xOf - "./lib/modules/$release/kernel/drivers/media/platform/qcom/iris/qcom-iris.ko" \
        > "$scratch/qcom-iris.ko"
    python3 "$project/scripts/prepare-salami-iris-boot.py" \
        "$SALAMI_IRIS_UDEV_ROOT" "$scratch/qcom-iris.ko" "$handoff" "$scratch/userdata-root.sh"
    handoff="$scratch/userdata-root.sh"
    sh -n "$handoff"
fi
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
    printf 'file /etc/ufs-layout %s 0644 0 0\n' "$scratch/ufs-layout"
    printf 'file /bin/phy-qcom-qmp-ufs.ko %s 0644 0 0\n' "$scratch/phy-qcom-qmp-ufs.ko"
    printf 'file /bin/salami-fastboot %s 0755 0 0\n' "$scratch/salami-fastboot"
    printf 'file /bin/userdata-root %s 0755 0 0\n' "$handoff"
    if [[ -n ${SALAMI_MM_IRIS_V3:-} ]]; then
        for name in msm.ko qcom-iris.ko; do
            printf 'file /etc/boot-%s %s/%s 0400 0 0\n' "$name" "$scratch" "$name"
        done
    fi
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
if [[ -n ${SALAMI_MM_IRIS_V3:-} ]]; then
    cp "$handoff" "$scratch/artifacts/userdata-root-mm.sh"
    aarch64-linux-gnu-objcopy --dump-section .notes="$scratch/artifacts/kernel.notes" \
        "$scratch/obj/vmlinux" "$scratch/notes-copy"
    (cd "$scratch" && sha256sum msm.ko qcom-iris.ko > artifacts/mm-drivers.sha256)
fi
if [[ -n ${SALAMI_IRIS_UDEV_ROOT:-} ]]; then
    cp "$handoff" "$scratch/artifacts/userdata-root-iris.sh"
fi
cp "$scratch/packed/boot.img" "$scratch/artifacts/boot-userdata.img"
cp "$scratch/packed/evidence/avb.txt" "$scratch/artifacts/avb-userdata.txt"
cp "$scratch/packed/kernel.config" "$scratch/packed/kernel-release.txt" "$scratch/build-id.txt" \
    "$work/kernel-package/$package" "$scratch/artifacts/"
(cd "$scratch/artifacts" && sha256sum -- * > SHA256SUMS && sha256sum --strict --quiet -c SHA256SUMS)
mv -T "$scratch/artifacts" "$out"
echo "Built $out"
