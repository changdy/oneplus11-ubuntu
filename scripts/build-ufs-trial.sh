#!/usr/bin/env bash
# Assemble a read-only internal-root trial from the already field-tested COS15 build.
set -euo pipefail
umask 077
if (( $# != 4 )); then
    echo 'Usage: build-ufs-trial.sh FIELD_BUILD STOCK_BOOT_GPT_DIR FIELD_EXT4 NEW_OUTPUT' >&2
    exit 2
fi
project=$(cd -- "$(dirname -- "$0")/.." && pwd)
base=$(realpath -e -- "$1")
stock=$(realpath -e -- "$2")
field=$(realpath -e -- "$3")
output=$(realpath -m -- "$4")
[[ ! -e $output && $output != *[!a-zA-Z0-9_./+-]* && -f $field ]]
mkdir -m 700 -- "$output"
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
stage=$output/work
mkdir -m 700 "$stage"
work=$base/work
release=7.3.5-salami-phosh-adsp
deb=linux-image-$release.deb
field_boot=45f2432d952f9431e08e655e77950050ddb495b5c81f1bdbc7b5351097eea900
field_root=360a75aa1de2d62e0bb6a435056e0a32592218b1a9262300350cf93e05ab06b3
field_image=d22616a444a88e1c831b4a3f5799dd026d02424dfe478f3a346996802f10f0c2
(cd "$base/artifacts" && sha256sum --quiet --strict -c SHA256SUMS)
printf '%s  %s\n' "$field_boot" "$base/artifacts/boot-phosh-usb.img" "$field_root" "$field" \
    "$field_image" "$work/kernel-build/arch/arm64/boot/Image" | sha256sum --strict --quiet -c -
[[ $(dpkg-deb -f "$base/artifacts/$deb" Version) == 1+salami20261204T145934Z ]]
cmp "$base/artifacts/kernel.config" "$work/kernel-build/.config"
mod=$work/kernel-build/fs/overlayfs/overlay.ko
[[ -z $(modinfo -F depends "$mod") && $(modinfo -F vermagic "$mod") == "$release "* ]]
ufs_phy=$work/kernel-build/drivers/phy/qualcomm/phy-qcom-qmp-ufs.ko
[[ -z $(modinfo -F depends "$ufs_phy") && $(modinfo -F vermagic "$ufs_phy") == "$release "* ]]
python3 "$project/scripts/make-ufs-trial-layout.py" "$stock" > "$stage/ufs-layout"
[[ $(wc -l <"$stage/ufs-layout") -eq 6 ]]
printf 'phb110-cos15-ufs-ro-%s\n' "$(date -u +%Y%m%dT%H%M%SZ)" > "$stage/build-id.txt"
cp -a --reflink=auto "$work/kernel-build" "$scratch/obj"
awk -v init="$project/scripts/initramfs/ufs-trial-init.sh" -v id="$stage/build-id.txt" '
    $1=="file" && $2=="/init" {$3=init; ++i}
    $1=="file" && $2=="/etc/build-id" {$3=id; ++b}
    $2!="/etc/root-partlabel" {print}
    END {if (i!=1 || b!=1) exit 1}
' "$work/initramfs/rootfs.list" > "$stage/ramfs.list"
printf 'file /etc/ufs-layout %s 0400 0 0\nfile /bin/overlay.ko %s 0400 0 0\n' "$stage/ufs-layout" "$mod" >> "$stage/ramfs.list"
printf 'file /bin/phy-qcom-qmp-ufs.ko %s 0400 0 0\n' "$ufs_phy" >> "$stage/ramfs.list"
"$work/initramfs/gen_init_cpio" -t 0 "$stage/ramfs.list" > "$scratch/trial.cpio"
make -s -C "$work/kernel" O="$scratch/obj" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- LOCALVERSION= \
    CONFIG_INITRAMFS_SOURCE="$scratch/trial.cpio" -j5 Image
grep -Fq "$scratch/trial.cpio" "$scratch/obj/usr/.initramfs_inc_data.cmd"
cmp "$work/kernel-build/Module.symvers" "$scratch/obj/Module.symvers"
cmp "$work/kernel-build/fs/overlayfs/overlay.ko" "$scratch/obj/fs/overlayfs/overlay.ko"
cmp "$ufs_phy" "$scratch/obj/drivers/phy/qualcomm/phy-qcom-qmp-ufs.ko"
dtb=arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dtb
cmp "$work/kernel-build/$dtb" "$scratch/obj/$dtb"
cp "$scratch/obj/$dtb" "$stage/salami.dtb"
cp "$scratch/obj/arch/arm64/boot/Image" "$stage/Image"
cat "$stage/Image" "$stage/salami.dtb" > "$scratch/obj/Image-dtb"
export MKBOOTIMG="$work/mkbootimg/mkbootimg.py" AVBTOOL="$work/avb/avbtool.py" CROSS_COMPILE=aarch64-linux-gnu-
SALAMI_BOOT_ONLY=1 sh "$work/reference/tools/package-kernel.sh" "$work/kernel" "$scratch/obj" "$scratch/package" ufs-trial
[[ $(cat "$scratch/package/kernel-release.txt") == "$release" ]]
cp "$scratch/package/boot.img" "$stage/boot-ufs-trial.img"
cp "$scratch/package/evidence/avb.txt" "$stage/avb.txt"
[[ $(stat -c %s "$stage/boot-ufs-trial.img") == 201326592 ]]
[[ "$field_boot" != "$(sha256sum "$stage/boot-ufs-trial.img" | cut -d' ' -f1)" ]]
cp "$base/artifacts/$deb" "$stage/"
cp "$base/artifacts/ADSP-SHA256SUMS" "$base/artifacts/kernel.config" "$stage/"
cp --reflink=auto --sparse=always "$field" "$scratch/root.ext4"
printf 'phb110-cos15-ro-v1\n' > "$scratch/purpose"
# Preserve a per-build host identity across boots with a volatile /etc.
# This personalized filesystem and its host private key stay in the private build area.
qemu-aarch64-static -L "$work/rootfs" "$work/rootfs/usr/bin/ssh-keygen" -q -t ed25519 -C salami-ufs-trial \
    -N '' -f "$scratch/ssh_host_ed25519_key"
awk '{print "192.168.77.2", $1, $2}' "$scratch/ssh_host_ed25519_key.pub" > "$stage/usb-known-hosts"
printf 'HostKey /etc/ssh/ssh_host_ed25519_key\n' > "$scratch/hostkey.conf"
printf '[device-salami-trial-usb]\nmatch-device=mac:02:00:00:00:77:02\nmanaged=0\n' > "$scratch/nm.conf"
install_root_file() {
    local source=$1 dest=$2 mode=$3
    debugfs -w -R "write $source $dest" "$scratch/root.ext4"
    debugfs -w -R "set_inode_field $dest mode $mode" "$scratch/root.ext4"
    debugfs -R "cat $dest" "$scratch/root.ext4" 2>/dev/null | cmp "$source" -
}
reference=$work/reference/rootfs/salami-device/usr/lib
install_root_file "$scratch/purpose" /etc/salami-internal-root 0100644
install_root_file "$scratch/hostkey.conf" /etc/ssh/sshd_config.d/05-salami-trial-hostkey.conf 0100644
install_root_file "$scratch/ssh_host_ed25519_key" /etc/ssh/ssh_host_ed25519_key 0100600
install_root_file "$scratch/ssh_host_ed25519_key.pub" /etc/ssh/ssh_host_ed25519_key.pub 0100644
install_root_file "$scratch/nm.conf" /etc/NetworkManager/conf.d/80-salami-trial-usb.conf 0100644
install_root_file "$reference/salami/usb-gadget" /usr/lib/salami/usb-gadget 0100755
install_root_file "$reference/systemd/network/50-salami-usb.network" /etc/systemd/network/50-salami-usb.network 0100644
install_root_file "$reference/systemd/system/salami-usb-gadget.service" /etc/systemd/system/salami-usb-gadget.service 0100644
for service in /usr/lib/systemd/system/systemd-networkd.service /etc/systemd/system/salami-usb-gadget.service; do
    link=/etc/systemd/system/multi-user.target.wants/${service##*/}
    debugfs -w -R "symlink $link $service" "$scratch/root.ext4"
    debugfs -R "stat $link" "$scratch/root.ext4" 2>/dev/null | grep -Fq "\"$service\""
done
e2fsck -fn "$scratch/root.ext4"
zstd -q -T3 -3 -c "$scratch/root.ext4" > "$stage/root-ufs-trial.ext4.zst"
root_sha=$(sha256sum "$scratch/root.ext4" | cut -d' ' -f1)
[[ $(zstd -dqc "$stage/root-ufs-trial.ext4.zst" | sha256sum | cut -d' ' -f1) == "$root_sha" ]]
cp "$base/artifacts/SOURCES.txt" "$stage/SOURCES.txt"
{
    printf 'trial-mode=read-only UFS with volatile overlay\nfield-boot-sha256=%s\nfield-ext4-sha256=%s\ntrial-ext4-sha256=%s\n' "$field_boot" "$field_root" "$root_sha"
    printf 'effective-initramfs-sha256=%s\n' "$(sha256sum "$scratch/trial.cpio" | cut -d' ' -f1)"
    printf 'early-ufs-phy-sha256=%s\n' "$(sha256sum "$ufs_phy" | cut -d' ' -f1)"
    sha256sum "$project/scripts/initramfs/ufs-trial-init.sh" "$project/scripts/make-ufs-trial-layout.py" "$project/scripts/build-ufs-trial.sh"
} >> "$stage/SOURCES.txt"
(cd "$stage" && sha256sum -- * > "$output/checks" && mv "$output/checks" SHA256SUMS && sha256sum --strict --quiet -c SHA256SUMS)
mv "$stage" "$output/artifacts"
echo "Trial artifacts: $output/artifacts"
