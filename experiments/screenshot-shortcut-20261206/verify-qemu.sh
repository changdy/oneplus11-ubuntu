#!/usr/bin/env bash
set -euo pipefail

if [ "${1:-}" != --private ]; then
    exec unshare --mount --propagation private bash "$0" --private "$@"
fi
shift
here=$(cd -- "$(dirname -- "$0")" && pwd)
output=$(realpath -e -- "${1:?build directory}")
work=$output/work
scratch=$(mktemp -d /opt/salami-build/qemu-screenshot.XXXXXXXX)
printf 'QEMU scratch: %s\n' "$scratch"
root=$scratch/root
disk=$scratch/usb.img
log=$scratch/serial.log
source=$work/rootfs
extracted=
report=$here/qemu-shortcut.log
stage=${SALAMI_SCREENSHOT_STAGE:-0}
if [[ $stage == 1 ]]; then report=$here/qemu-shortcut-fixture.log; fi
report=${SALAMI_SCREENSHOT_REPORT:-$report}

finish() {
    if [[ -f $log ]]; then cp -- "$log" "$report"; fi
    if mountpoint -q "$root"; then umount "$root"; fi
    if mountpoint -q "$scratch/lower"; then umount "$scratch/lower"; fi
    rm -f -- "$disk"
    if [[ -n $extracted ]]; then rm -rf -- "$extracted"; fi
}
trap finish EXIT
mkdir "$scratch"/{module,lower,upper,work,root}
if [[ $stage == 0 ]]; then
    extracted=$scratch/delivered-root
    mkdir "$extracted"
    tar --xattrs --xattrs-include='*' --acls --numeric-owner -xpf "$output/artifacts/rootfs.tar.xz" -C "$extracted"
    source=$extracted
    grep -Fxq CONFIG_INPUT_UINPUT=y "$output/artifacts/kernel.config"
    test -x "$source/usr/lib/salami/screenshot-keys"
    test -f "$source/usr/lib/udev/rules.d/70-salami-screenshot-keys.rules"
    test -f "$source/usr/lib/systemd/system/salami-screenshot-keys.service"
    chroot "$source" dpkg-query -W phosh phoc python3-evdev
fi
mount --bind "$source" "$scratch/lower"
mount -o remount,bind,ro "$scratch/lower"
mount -t overlay overlay -o "lowerdir=$scratch/lower,upperdir=$scratch/upper,workdir=$scratch/work" "$root"

install -m 644 "$here/fixture.c" "$scratch/module/"
printf 'obj-m := salami_chord_fixture.o\nsalami_chord_fixture-y := fixture.o\n' > "$scratch/module/Makefile"
if [[ $stage == 1 ]]; then
    repo=$(cd -- "$here/../.." && pwd)
    cached=/tmp/salami-libcamera-spa.k2ahLEEj
    (
        cd "$scratch"
        printf '%s\n' 'deb [arch=arm64 signed-by=/usr/share/keyrings/ubuntu-archive-keyring.gpg] https://ports.ubuntu.com/ubuntu-ports resolute main universe' > sources.list
        apt-get -o APT::Architecture=arm64 -o "Dir::State::lists=$cached/lists" \
            -o "Dir::Etc::sourcelist=$scratch/sources.list" -o Dir::Etc::sourceparts=- \
            download python3-evdev:arm64
    )
    dpkg-deb -x "$scratch"/python3-evdev_*_arm64.deb "$root"
    install -m 644 "$repo/config/70-salami-screenshot-keys.rules" "$root/usr/lib/udev/rules.d/"
    install -m 644 "$repo/config/salami-screenshot-keys.service" "$root/usr/lib/systemd/system/"
    install -m 755 "$repo/scripts/salami-screenshot-keys.py" "$root/usr/lib/salami/screenshot-keys"
    mkdir -p "$scratch/module/input/misc"
    cp "$work/kernel/drivers/input/input-compat.h" "$scratch/module/input/"
    cp "$work/kernel/drivers/input/misc/uinput.c" "$scratch/module/input/misc/"
    printf 'obj-m += uinput.o\nuinput-y := input/misc/uinput.o\n' >> "$scratch/module/Makefile"
fi
make -s -C "$work/kernel" O="$work/kernel-build" M="$scratch/module" \
    ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- modules
install -D -m 644 "$scratch/module/salami_chord_fixture.ko" "$root/fixture/salami_chord_fixture.ko"
if [[ $stage == 1 ]]; then install -m 644 "$scratch/module/uinput.ko" "$root/fixture/"; fi
install -m 755 "$here"/{guest.sh,session.sh} "$root/fixture/"
install -m 644 "$here/check-events.py" "$here/../hardware-peripherals-20261205/torch-trial/phoc-headless.ini" "$root/fixture/"

cat > "$root/etc/systemd/system/salami-screenshot-fixture.service" <<'UNIT'
[Unit]
Requires=dbus.service systemd-logind.service systemd-udevd.service
After=dbus.service systemd-logind.service systemd-udevd.service

[Service]
Type=oneshot
ExecStart=/fixture/guest.sh
StandardOutput=journal+console
StandardError=journal+console
UNIT
cat > "$root/etc/systemd/system/salami-screenshot-fixture.target" <<'UNIT'
[Unit]
Requires=salami-screenshot-fixture.service
After=salami-screenshot-fixture.service
UNIT
ln -sfn salami-screenshot-fixture.target "$root/etc/systemd/system/default.target"
ln -sfn /dev/null "$root/etc/systemd/system/systemd-udev-trigger.service"
ln -sfn /dev/null "$root/etc/systemd/system/ldconfig.service"
mkdir -p "$root/etc/systemd/system.conf.d"
printf '[Manager]\nShowStatus=no\nLogLevel=notice\n' > "$root/etc/systemd/system.conf.d/90-salami-fixture.conf"
# Keep simulated power presses from powering off the test guest via logind.
mkdir -p "$root/etc/systemd/logind.conf.d"
printf '[Login]\nHandlePowerKey=ignore\nHandlePowerKeyLongPress=ignore\n' > "$root/etc/systemd/logind.conf.d/90-salami-fixture.conf"

truncate -s 8G "$disk"
sfdisk --quiet --no-reread --no-tell-kernel "$disk" <<'GPT'
label: gpt
unit: sectors

start=2048, size=16773120, type=linux, name="salami_phosh_usb"
GPT
mke2fs -q -t ext4 -F -b 4096 -d "$root" -E offset=1048576 "$disk" 2096640

timeout --kill-after=3s 650s qemu-system-aarch64 -machine virt -cpu cortex-a72 -m 2048 -smp 2 \
    -kernel "$work/kernel-build/arch/arm64/boot/Image" \
    -device qemu-xhci,id=xhci -drive if=none,id=rootusb,format=raw,file="$disk" \
    -device usb-storage,bus=xhci.0,drive=rootusb \
    -nographic -serial stdio -monitor none -nic none -no-reboot > "$log" 2>&1
grep -aE 'SYSTEMD_WANTS=|Chord order|single .*power press|volume-down press|SALAMI_SCREENSHOT_KEYS_' "$log"
grep -aFq SALAMI_SCREENSHOT_KEYS_PASS "$log"
