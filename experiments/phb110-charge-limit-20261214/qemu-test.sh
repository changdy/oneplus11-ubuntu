#!/usr/bin/env bash
# Two cold boots of a disposable USB disk, no external network or physical devices.
set -euo pipefail
if [[ ${1:-} != --private ]]; then
    exec unshare --mount --propagation private bash "$0" --private "$@"
fi
shift
if [[ $# != 4 ]]; then
    echo "Usage: $0 PHOSH_WORK BUILD_OUTPUT STOCK_ARM64_DEB NEW_LINUX_OUTPUT" >&2
    exit 2
fi
base=$(realpath -e -- "$1")
build=$(realpath -e -- "$2")
stock=$(realpath -e -- "$3")
scratch=$(realpath -m -- "$4")
mkdir -m 700 -- "$scratch"
cd "$scratch"
mkdir lower upper work root
mount --bind "$base/rootfs" lower
mount -o remount,bind,ro lower
mount -t overlay overlay -o "lowerdir=$scratch/lower,upperdir=$scratch/upper,workdir=$scratch/work" root
fixture=root/usr/local/libexec/test-mm-reconnect
units=root/etc/systemd/system
mkdir -p "$fixture" "$units/mm-reconnect.target.wants"
install -m644 "$stock" "$fixture/80-salami-charge-limit.rules"
install -m644 "$build/simulated_battery.ko" "$fixture/simulated_battery.ko"
install -m755 "$(dirname "$0")/guest.sh" "$fixture/check"
cat > "$units/mm-reconnect.target" <<'UNIT'
[Unit]
Description=ModemManager package checks
Requires=basic.target
After=basic.target
UNIT
cat > "$units/mm-reconnect.service" <<'UNIT'
[Unit]
After=basic.target
[Service]
Type=oneshot
ExecStart=/bin/bash /usr/local/libexec/test-mm-reconnect/check
StandardOutput=journal+console
StandardError=journal+console
TimeoutStartSec=420
UNIT
ln -s ../mm-reconnect.service "$units/mm-reconnect.target.wants/"
ln -sfn mm-reconnect.target "$units/default.target"
ln -sfn /dev/null "$units/systemd-udev-trigger.service"
truncate -s 8G usb.img
trap 'rm -f -- "$scratch/usb.img"' EXIT
sfdisk --quiet --no-reread --no-tell-kernel usb.img <<'GPT'
label: gpt
unit: sectors
start=2048, size=16773120, type=linux, name="salami_phosh_usb"
GPT
mke2fs -q -t ext4 -F -b 4096 -d root -E offset=1048576 usb.img 2096640
for phase in ENABLE RESTORE; do
    timeout -k 5s 510s qemu-system-aarch64 -machine virt -cpu cortex-a72 -m 1536 -smp 4 \
        -kernel "$base/kernel-build/arch/arm64/boot/Image" -nographic -serial stdio \
        -monitor none -nic none -no-reboot -device qemu-xhci,id=xhci \
        -drive if=none,id=usb,format=raw,file=usb.img -device usb-storage,bus=xhci.0,drive=usb \
        </dev/null > "$phase.log" 2>&1
    grep -aE 'CHARGE_|LIMIT=|[Ee]rror|simulated_battery' "$phase.log" | tail -20 || :
    grep -aFq "CHARGE_${phase}_PASS" "$phase.log"
done
