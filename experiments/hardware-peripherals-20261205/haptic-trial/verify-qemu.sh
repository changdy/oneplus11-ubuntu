set -euo pipefail
if [ "${1:-}" != --private ]; then
    exec unshare --mount --propagation private bash "$0" --private
fi

here=$(cd -- "$(dirname -- "$0")" && pwd)
repo=${here%/build/hardware-peripherals-20261205/haptic-trial}
base=/opt/salami-build/phosh-adsp-numeric-ssh-20261204T145126Z/work
root_source=/opt/salami-build/phosh-peripherals-20261205T155157Z/work/rootfs
out=$base/kernel-build
scratch=$(mktemp -d /tmp/salami-haptic-qemu.XXXXXXXX)
root=$scratch/root

cleanup() {
    if mountpoint -q "$root"; then umount "$root"; fi
    if mountpoint -q "$scratch/lower"; then umount "$scratch/lower"; fi
    if mountpoint -q "$scratch"; then umount "$scratch"; fi
    rmdir "$scratch"
}
trap cleanup EXIT
mount -t tmpfs -o mode=0700,size=4600M tmpfs "$scratch"
mkdir "$scratch"/{module,lower,upper,work,root}
mount --bind "$root_source" "$scratch/lower"
mount -o remount,bind,ro "$scratch/lower"
mount -t overlay overlay -o "lowerdir=$scratch/lower,upperdir=$scratch/upper,workdir=$scratch/work" "$root"

cp "$here/fixture.c" "$scratch/module/"
printf 'obj-m := salami_haptic_fixture.o\nsalami_haptic_fixture-y := fixture.o\n' > "$scratch/module/Makefile"
make -s -C "$base/kernel" O="$out" M="$scratch/module" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- modules
install -D -m 644 "$scratch/module/salami_haptic_fixture.ko" "$root/fixture/salami_haptic_fixture.ko"
install -m 755 "$here"/{guest.sh,session.sh} "$root/fixture/"
install -D -m 644 "$repo/config/70-salami-feedbackd.rules" "$root/usr/lib/udev/rules.d/70-salami-feedbackd.rules"

cat > "$root/etc/systemd/system/salami-haptic-qemu.service" <<'UNIT'
[Unit]
Requires=dbus.service systemd-logind.service systemd-udevd.service
After=dbus.service systemd-logind.service systemd-udevd.service

[Service]
Type=oneshot
ExecStart=/fixture/guest.sh
StandardOutput=journal+console
StandardError=journal+console
UNIT
cat > "$root/etc/systemd/system/salami-haptic-qemu.target" <<'UNIT'
[Unit]
Requires=salami-haptic-qemu.service
After=salami-haptic-qemu.service
UNIT
ln -sfn salami-haptic-qemu.target "$root/etc/systemd/system/default.target"
# The virt bus scan can hang. The fixture still emits its normal input add event.
ln -sfn /dev/null "$root/etc/systemd/system/systemd-udev-trigger.service"

disk=$scratch/usb.img
truncate -s 8G "$disk"
sfdisk --quiet --no-reread --no-tell-kernel "$disk" <<'GPT'
label: gpt
unit: sectors

start=2048, size=16773120, type=linux, name="salami_phosh_usb"
GPT
mke2fs -q -t ext4 -F -b 4096 -d "$root" -E offset=1048576 "$disk" 2096640

log=$here/qemu-haptic.log
timeout --kill-after=3s 200s qemu-system-aarch64 -machine virt -cpu cortex-a72 -m 1536 -smp 4 \
    -kernel "$out/arch/arm64/boot/Image" \
    -device qemu-xhci,id=xhci -drive if=none,id=rootusb,format=raw,file="$disk" \
    -device usb-storage,bus=xhci.0,drive=rootusb \
    -nographic -serial stdio -monitor none -nic none -no-reboot > "$log" 2>&1
grep -E 'FEEDBACKD_TYPE|Active salami session|effect id=|playback id=|SALAMI_HAPTIC_QEMU' "$log"
grep -aFq SALAMI_HAPTIC_QEMU_PASS "$log"
