#!/bin/bash
set -euo pipefail

status=failed
finish() {
    if [[ $status == passed ]]; then
        echo SALAMI_FEEDBACKD_SLIDER_QEMU_PASS
    else
        echo "SALAMI_FEEDBACKD_SLIDER_QEMU_FAIL stage=$stage"
        if [[ -r /run/hall-udev.txt ]]; then cat /run/hall-udev.txt; fi
        grep -H . /sys/class/input/event*/device/name || :
        dmesg | grep -E 'ist8801|Alert slider|hall fixture' | tail -10 || :
    fi
    systemctl --no-block poweroff
}
trap finish EXIT

stage=load-slider-driver
insmod /fixture/ist8801-hall.ko
stage=load-i2c-fixture
insmod /fixture/salami_hall_fixture.ko

stage=udev
for event in /sys/class/input/event*; do
    if [[ $(<"$event/device/name") == 'Alert slider' ]]; then
        device=/dev/input/${event##*/}
        break
    fi
done
test -n "${device:-}"
devpath=$(udevadm info --query=path --name="$device")
echo "Checking udev event $device at $devpath"
udevadm trigger --action=change "/sys$devpath"
for attempt in {1..30}; do
    if udevadm info --query=property "$device" > /run/hall-udev.txt &&
        grep -qx 'FEEDBACKD_TYPE=alert-slider' /run/hall-udev.txt; then
        break
    fi
    sleep 1
done
if ! grep -qx 'FEEDBACKD_TYPE=alert-slider' /run/hall-udev.txt; then
    udevadm test --action=change "/sys$devpath" 2>&1 | grep -E 'feedbackd|FEEDBACKD_TYPE|Salami alert slider' || :
fi
grep -Fx FEEDBACKD_TYPE=alert-slider /run/hall-udev.txt
grep -E '^TAGS=.*:uaccess:' /run/hall-udev.txt

stage=profiles
export XDG_RUNTIME_DIR=/run/hall-fixture
install -m 700 -d "$XDG_RUNTIME_DIR"
export GSETTINGS_BACKEND=memory
dbus-run-session -- bash /fixture/feedbackd-profiles.sh "$device"
rmmod salami_hall_fixture
rmmod ist8801_hall
status=passed
