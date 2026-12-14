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
install -m 0644 "$stock" "$units/81voltd.service.d/65-salami.conf"
install -m 0755 "$build/package/usr/sbin/ModemManager" root/usr/sbin/ModemManager
sha256sum root/usr/sbin/ModemManager
unlink "$units/ModemManager.service.wants/81voltd.service"
cat > "$units/81voltd.service.d/99-test.conf" <<'TEST'
[Service]
ExecStart=
ExecStart=/usr/bin/sleep 240
BindReadOnlyPaths=/usr/local/libexec/test-mm-reconnect/mmcli:/usr/bin/mmcli
TEST
cat > "$fixture/mmcli" <<'STUB'
#!/bin/sh
test "$*" = "-m any -K --timeout=3" || exit 11
test -e /run/test-registration || exit 1
echo "modem.generic.state-failed-reason : connected"
echo "modem.generic.state             : $(cat /run/test-registration)"
STUB
chmod 755 "$fixture/mmcli"
cat > "$fixture/check" <<'GUEST'
#!/usr/bin/env bash
set -Eeuo pipefail
cd /usr/local/libexec/test-mm-reconnect
trap 'echo "IMS_FAIL line=$LINENO"; systemctl status 81voltd.service || :; journalctl -b -u ModemManager -u 81voltd --no-pager | tail -25' ERR
trap 'systemctl --no-block poweroff' EXIT
v=81voltd.service
m=ModemManager.service
marker=/var/lib/rmtfs/.salami-mobile-ready
link=/etc/systemd/system/ModemManager.service.wants/81voltd.service
mkdir -p /var/lib/rmtfs
check_ui() {
    systemctl --quiet is-active "$m"
    systemctl show "$m" -p Wants --value | grep -wqF "$v"
    systemctl show "$v" -p After --value | grep -wqF "$m"
    systemctl show "$v" -p BindsTo --value | grep -wqF "$m"
    test "$(systemctl show "$v" -p PrivateNetwork --value)" = no
    test "$(readlink "$link")" = /usr/lib/systemd/system/81voltd.service
    test "$(systemctl show "$m" -p NRestarts --value)" = 0
}
if test ! -f installed; then
    test ! -e "$marker"
    systemctl start "$m"
    old=$(systemctl show "$m" -p MainPID --value)
    systemctl add-wants "$m" "$v"
    systemctl daemon-reload
    check_ui
    systemctl start "$m"
    sleep 1
    test "$(systemctl show "$v" -p ConditionResult --value)" = no
    test "$(systemctl show "$v" -p ActiveState --value)" = inactive
    test "$(systemctl show "$m" -p MainPID --value)" = "$old"
    echo "IMS_GUARD_PASS not ready, no start; unchanged ModemManager PID"
    touch "$marker"
    touch installed
    echo IMS_SETUP_PASS
else
    test -f "$marker"
    systemctl start "$m"
    check_ui
    sleep 2
    test "$(systemctl show "$v" -p ActiveState --value)" = activating
    echo connecting >/run/test-registration
    sleep 2
    test "$(systemctl show "$v" -p ActiveState --value)" = activating
    echo registered >/run/test-registration
    sleep 1
    echo connecting >/run/test-registration
    sleep 3
    test "$(systemctl show "$v" -p ActiveState --value)" = activating
    echo connected >/run/test-registration
    sleep 5
    systemctl is-active --quiet "$v"
    echo "IMS_DELAY_PASS modem not present, connecting and unstable held until connected"
    systemctl stop "$m"
    test "$(systemctl show "$v" -p ActiveState --value)" = inactive
    echo registered >/run/test-registration
    systemctl start "$m"
    sleep 5
    systemctl is-active --quiet "$v"
    echo "IMS_NO_DATA_PASS registered with data off after MM stop/start"
    systemctl stop "$m"
    echo disabled >/run/test-registration
    systemctl start "$m"
    sleep 3
    test "$(systemctl show "$v" -p ActiveState --value)" = activating
    sleep 45
    systemctl is-active --quiet "$v"
    check_ui
    echo "IMS_TIMEOUT_PASS starts after 45s, MM stays active"
    systemctl stop "$m"
    unlink "$link"
    systemctl daemon-reload
    systemctl start "$m"
    sleep 1
    test "$(systemctl show "$v" -p ActiveState --value)" = inactive
    echo IMS_ROLLBACK_PASS
fi
GUEST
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
for phase in SETUP ROLLBACK; do
    timeout -k 5s 510s qemu-system-aarch64 -machine virt -cpu cortex-a72 -m 1536 -smp 4 \
        -kernel "$base/kernel-build/arch/arm64/boot/Image" -nographic -serial stdio \
        -monitor none -nic none -no-reboot -device qemu-xhci,id=xhci \
        -drive if=none,id=usb,format=raw,file=usb.img -device usb-storage,bus=xhci.0,drive=usb \
        </dev/null > "$phase.log" 2>&1
    grep -E 'IMS_|81voltd.*(warning|parse|failed)' "$phase.log" || :
    grep -Fq "IMS_${phase}_PASS" "$phase.log"
done
