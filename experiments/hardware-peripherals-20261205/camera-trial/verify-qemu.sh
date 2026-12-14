set -euo pipefail
here=$(cd -- "$(dirname -- "$0")" && pwd)
log=${SALAMI_CAMERA_QEMU_LOG:-$here/qemu-camera.log}
base=/opt/salami-build/phosh-adsp-numeric-ssh-20261204T145126Z/work
out=$base/kernel-build
if [[ $# == 1 ]]; then
    work=$(realpath -- "$1")
    case "$work" in /tmp/salami-qemu-camera.*) ;; *) exit 2;; esac
    test -x "$work/root/usr/bin/cam"
else
work=$(mktemp -d /tmp/salami-qemu-camera.XXXXXXXX)
printf '%s\n' "$work" > "$here/qemu-work-path.txt"
root=$work/root
mkdir -p "$work/modules" "$work/packages"

for directory in drivers/media/test-drivers/vimc drivers/media/common/v4l2-tpg; do
    cp -a "$base/kernel/$directory" "$work/modules/"
done
printf 'obj-m += v4l2-tpg/ vimc/\n' > "$work/modules/Makefile"
sed -i 's/obj-$(CONFIG_VIDEO_VIMC)/obj-m/' "$work/modules/vimc/Makefile"
sed -i 's/obj-$(CONFIG_VIDEO_V4L2_TPG)/obj-m/' "$work/modules/v4l2-tpg/Makefile"
make -s -C "$base/kernel" O="$out" M="$work/modules" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- modules

original=/opt/salami-build/phosh-peripherals-20261205T155157Z/work/rootfs
cp -a --reflink=auto "$original" "$root"
release=$(cat "$out/include/config/kernel.release")
test -d "$root/lib/modules/$release"
install -D -m 644 "$work/modules/vimc/vimc.ko" "$root/lib/modules/$release/extra/vimc.ko"
install -D -m 644 "$work/modules/v4l2-tpg/v4l2-tpg.ko" "$root/lib/modules/$release/extra/v4l2-tpg.ko"
depmod -b "$root" "$release"

fi

root=$work/root
original=/opt/salami-build/phosh-peripherals-20261205T155157Z/work/rootfs
cache=/tmp/salami-libcamera-spa.k2ahLEEj
test -s "$cache/apt/sources.list"
opts=( -o APT::Architecture=arm64 -o "Dir::State::lists=$cache/lists"
    -o "Dir::Etc::sourcelist=$cache/apt/sources.list" -o Dir::Etc::sourceparts=-
    -o "Dir::State::status=$original/var/lib/dpkg/status" -o "Dir::Cache::archives=$work/packages" )
camera_version=$(grep -m1 '^libcamera0.7[[:space:]]' "${original%/work/rootfs}/artifacts/packages.tsv" | cut -f2)
gstreamer_version=$(grep -m1 '^libgstreamer1.0-0[[:space:]]' "${original%/work/rootfs}/artifacts/packages.tsv" | cut -f2)
apt-get "${opts[@]}" -y --no-install-recommends --download-only install \
    "libcamera-tools:arm64=$camera_version" "libcamera-ipa:arm64=$camera_version" \
    "gstreamer1.0-tools:arm64=$gstreamer_version" libspa-0.2-libcamera:arm64
for package in "$work"/packages/*.deb; do
    dpkg-deb -x "$package" "$root"
    sha256sum "$package"
done | tee "$here/qemu-package-hashes.txt"

if [[ -L "$root/sbin/init" ]]; then
    unlink "$root/sbin/init"
fi
install -m 755 "$here/guest.sh" "$root/sbin/init"
install -D -m 755 "$base/initramfs/busybox" "$root/fixture/busybox"
install -D -m 755 "$here/pipewire.sh" "$root/fixture/pipewire.sh"
install -D -m 644 "$here/../../../config/70-salami-camera.rules" "$root/usr/lib/udev/rules.d/70-salami-camera.rules"
test -x "$root/sbin/init"
disk=$(mktemp "$work/usb.XXXXXXXX.img")
truncate -s 8G "$disk"
sfdisk --quiet --no-reread --no-tell-kernel "$disk" <<'EOF'
label: gpt
unit: sectors

start=2048, size=16773120, type=linux, name="salami_phosh_usb"
EOF
mke2fs -q -t ext4 -F -b 4096 -d "$root" -E offset=1048576 "$disk" 2096640
timeout --kill-after=3s 210s qemu-system-aarch64 -machine virt -cpu cortex-a72 -m 2048 -smp 4 \
    -kernel "$out/arch/arm64/boot/Image" \
    -device qemu-xhci,id=xhci -drive if=none,id=rootusb,format=raw,file="$disk" \
    -device usb-storage,bus=xhci.0,drive=rootusb -nographic -serial stdio -monitor none -nic none -no-reboot \
    -snapshot > "$log" 2>&1
grep -E 'SALAMI_CAMERA_QEMU|GStreamer obtained|PipeWire exported|cam obtained' "$log"
grep -Fq SALAMI_CAMERA_QEMU_PASS "$log"
