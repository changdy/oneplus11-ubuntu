#!/usr/bin/env bash
# Package the matching RPMh candidate modules over the installed root in RAM.
set -euo pipefail
umask 077
if [[ ${1:-} != --private-mounts ]]; then
    exec unshare --mount --propagation private bash "$0" --private-mounts "$@"
fi
shift
if [[ $# != 3 || $EUID != 0 ]]; then
    echo 'Usage (as root): build-rpmh-ram-trial.sh PHOSH_BUILD STOCK_GPT_BACKUP NEW_OUTPUT' >&2
    exit 2
fi

project=$(cd -- "$(dirname -- "$0")/.." && pwd)
base=$(realpath -e -- "$1")
stock=$(realpath -e -- "$2")
out=$(realpath -m -- "$3")
[[ ! -e $out && $out != *[!a-zA-Z0-9_./+-]* ]]
work=$base/work
obj=$work/kernel-build
src=$work/kernel
base_cpio=$work/initramfs/firstboot.cpio
release=$(<"$obj/include/config/kernel.release")
[[ $release == 7.3.5-salami-phosh-adsp-rpmh-trial ]]
grep -Fxq 'CONFIG_INITRAMFS_FORCE=y' "$obj/.config"
git -C "$src" apply --reverse --check "$project/patches/salami-rpmh-tcs.patch"
kernel_package=$work/kernel-package/linux-image-$release.deb
(cd "$work/kernel-package" && sha256sum --check --strict --quiet SHA256SUMS)

mkdir -m 700 -- "$out"
scratch=$(mktemp -d "$(dirname -- "$base")/rpmh-ram-pack.XXXXXXXX")
cleanup() {
    if mountpoint -q "$base_cpio"; then umount "$base_cpio" || return; fi
    if mountpoint -q "$obj"; then umount "$obj" || return; fi
    if mountpoint -q "$scratch/lower"; then umount "$scratch/lower" || return; fi
    rm -rf -- "$scratch"
}
trap cleanup EXIT
mkdir "$scratch/"{lower,upper,work,payload}

build_id="rpmh-ram-$(date -u +%Y%m%dT%H%M%SZ)"
printf '%s\n' "$build_id" > "$out/build-id.txt"
printf '%s\n' phb110-ubuntu-userdata-20261205T050700Z > "$scratch/base-build"
python3 "$project/scripts/make-ufs-trial-layout.py" "$stock" > "$out/ufs-layout"
[[ $(wc -l <"$out/ufs-layout") == 6 ]]
dpkg-deb -x "$kernel_package" "$scratch/deb"
depmod -b "$scratch/deb" "$release"
mkdir -p "$scratch/payload/usr/lib/modules"
mv "$scratch/deb/lib/modules/$release" "$scratch/payload/usr/lib/modules/"
modules=$scratch/payload/usr/lib/modules/$release
test -s "$modules/modules.dep"
for path in fs/overlayfs/overlay drivers/phy/qualcomm/phy-qcom-qmp-ufs; do
    module=$modules/kernel/$path.ko
    [[ $(modinfo -F vermagic "$module") == "$release "* && -z $(modinfo -F depends "$module") ]]
done
units=$scratch/payload/etc/systemd/system
mkdir -p "$units/timers.target.wants" "$scratch/payload/etc/udev/rules.d"
cat > "$units/salami-rpmh-trial-return.service" <<'EOF'
[Unit]
Description=Return from the temporary Salami RPMh trial
ConditionPathExists=/run/salami-userdata-trial/boot-id

[Service]
Type=oneshot
ExecStart=/usr/bin/systemctl --no-block reboot
EOF
cat > "$units/salami-rpmh-trial-return.timer" <<'EOF'
[Unit]
Description=Return to the installed Salami boot
ConditionPathExists=/run/salami-userdata-trial/boot-id

[Timer]
OnBootSec=180s
AccuracySec=1s

[Install]
WantedBy=timers.target
EOF
ln -s ../salami-rpmh-trial-return.timer "$units/timers.target.wants/"
cat > "$scratch/payload/etc/udev/rules.d/60-salami-ufs-read-only.rules" <<'EOF'
ACTION=="add", SUBSYSTEM=="block", KERNELS=="1d84000.ufshc", ATTR{ro}=="0", RUN+="/usr/sbin/blockdev --setro %N"
EOF
tar --numeric-owner --owner=0 --group=0 --sort=name -cpf "$scratch/upper.tar" -C "$scratch/payload" .
(cd "$scratch" && sha256sum upper.tar) > "$out/upper-manifest.txt"
aarch64-linux-gnu-gcc -static -Os -s "$project/scripts/initramfs/reboot-fastboot.c" -o "$scratch/salami-fastboot"
awk -v init="$project/scripts/initramfs/ufs-trial-init.sh" -v id="$out/build-id.txt" '
    $2=="/init" {$3=init; i++}
    $2=="/etc/build-id" {$3=id; b++}
    $2!="/etc/root-partlabel" {print}
    END {if (i!=1 || b!=1) exit 1}
' "$work/initramfs/rootfs.list" > "$scratch/ramfs.list"
cat >> "$scratch/ramfs.list" <<EOF
file /etc/ufs-layout $out/ufs-layout 0400 0 0
file /etc/userdata-base-build $scratch/base-build 0400 0 0
file /bin/overlay.ko $modules/kernel/fs/overlayfs/overlay.ko 0400 0 0
file /bin/phy-qcom-qmp-ufs.ko $modules/kernel/drivers/phy/qualcomm/phy-qcom-qmp-ufs.ko 0400 0 0
file /bin/salami-fastboot $scratch/salami-fastboot 0755 0 0
file /bin/userdata-root $project/scripts/initramfs/userdata-overlay-root.sh 0400 0 0
dir /overlay-payload 0700 0 0
file /overlay-payload/upper.tar $scratch/upper.tar 0400 0 0
file /overlay-payload/SHA256SUMS $out/upper-manifest.txt 0400 0 0
EOF
sh -n "$project/scripts/initramfs/userdata-overlay-root.sh"
"$work/initramfs/gen_init_cpio" -t 0 "$scratch/ramfs.list" > "$scratch/ram.cpio"
sha256sum "$base_cpio" "$obj/arch/arm64/boot/Image" > "$scratch/base.sha256"
mount --bind "$obj" "$scratch/lower"
mount -o remount,bind,ro "$scratch/lower"
mount -t overlay overlay -o "lowerdir=$scratch/lower,upperdir=$scratch/upper,workdir=$scratch/work" "$obj"
mount --bind "$scratch/ram.cpio" "$base_cpio"
make -s -C "$src" O="$obj" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- LOCALVERSION= -j4 Image
gzip -dc "$obj/usr/initramfs_inc_data" | cmp - "$scratch/ram.cpio"
cmp "$obj/.config" "$scratch/lower/.config"
cmp "$obj/Module.symvers" "$scratch/lower/Module.symvers"
[[ $(<"$obj/include/config/kernel.release") == "$release" ]]

cp "$obj/arch/arm64/boot/Image" "$out/Image-rpmh-ram"
dtb=$obj/arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dtb
cp "$dtb" "$out/salami.dtb"
cat "$out/Image-rpmh-ram" "$out/salami.dtb" > "$obj/Image-dtb"
export MKBOOTIMG=$work/mkbootimg/mkbootimg.py AVBTOOL=$work/avb/avbtool.py CROSS_COMPILE=aarch64-linux-gnu-
SALAMI_BOOT_ONLY=1 sh "$work/reference/tools/package-kernel.sh" \
    "$src" "$obj" "$scratch/package" rpmh-ram
install -m 600 "$scratch/package/boot.img" "$out/boot-rpmh-ram.img"
cp "$scratch/package/evidence/avb.txt" "$out/avb.txt"
cp "$obj/.config" "$out/kernel.config"
umount "$base_cpio"
umount "$obj"
sha256sum --check --strict --quiet "$scratch/base.sha256"
sha256sum "$kernel_package" "$project/patches/salami-rpmh-tcs.patch" "$0" \
    "$project/scripts/initramfs/"{ufs-trial-init.sh,userdata-overlay-root.sh,reboot-fastboot.c} > "$out/SOURCES.txt"
(cd "$out" && sha256sum -- * > "$scratch/checks" && mv "$scratch/checks" SHA256SUMS &&
    sha256sum --check --strict --quiet SHA256SUMS)
printf 'Built verified RAM boot image: %s/boot-rpmh-ram.img\n' "$out"
