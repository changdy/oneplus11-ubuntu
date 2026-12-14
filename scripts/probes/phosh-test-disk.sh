#!/usr/bin/env bash
# Sourced by QEMU tests after unshare. Use a private read-only lower tree
# and keep all guest changes inside a new disposable disk.
phosh_test_root() {
    mkdir -m 700 -- "$scratch"
    cd "$scratch"
    mkdir lower upper work root
    mount --bind "$base/rootfs" lower
    mount -o remount,bind,ro lower
    mount -t overlay overlay -o "lowerdir=$scratch/lower,upperdir=$scratch/upper,workdir=$scratch/work" root
    fixture=root/usr/local/libexec/salami-check
    units=root/etc/systemd/system
    mkdir -p "$fixture" "$units/salami-check.target.wants"
}

phosh_test_disk() {
cat > "$units/salami-check.target" <<'UNIT'
[Unit]
Description=Salami offline rootfs checks
Requires=basic.target
After=basic.target
UNIT
cat > "$units/salami-check.service" <<'UNIT'
[Unit]
After=basic.target
[Service]
Type=oneshot
ExecStart=/bin/bash /usr/local/libexec/salami-check/check
StandardOutput=journal+console
StandardError=journal+console
TimeoutStartSec=420
UNIT
ln -s ../salami-check.service "$units/salami-check.target.wants/"
ln -sfn salami-check.target "$units/default.target"
ln -sfn /dev/null "$units/systemd-udev-trigger.service"
truncate -s 8G usb.img
trap 'rm -f -- "$scratch/usb.img"' EXIT
sfdisk --quiet --no-reread --no-tell-kernel usb.img <<'GPT'
label: gpt
unit: sectors
start=2048, size=16773120, type=linux, name="salami_phosh_usb"
GPT
mke2fs -q -t ext4 -F -b 4096 -d root -E offset=1048576 usb.img 2096640
}

phosh_test_boot() {
    local phase=$1
    timeout -k 5s 510s qemu-system-aarch64 -machine virt -cpu cortex-a72 -m 1536 -smp 4 \
        -kernel "$base/kernel-build/arch/arm64/boot/Image" -nographic -serial stdio \
        -monitor none -nic none -no-reboot -device qemu-xhci,id=xhci \
        -drive if=none,id=usb,format=raw,file=usb.img -device usb-storage,bus=xhci.0,drive=usb \
        </dev/null > "$phase.log" 2>&1
}
