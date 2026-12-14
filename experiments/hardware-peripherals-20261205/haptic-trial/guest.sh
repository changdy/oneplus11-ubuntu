#!/bin/bash
set -euo pipefail

stage=register
finish() {
    status=$?
    trap - EXIT
    if [[ $status == 0 ]]; then
        echo SALAMI_HAPTIC_QEMU_PASS
    else
        echo "SALAMI_HAPTIC_QEMU_FAIL stage=$stage status=$status"
        if [[ -n ${device:-} ]]; then
            udevadm info --query=property "$device" || :
            stat "$device" || :
        fi
        journalctl -b -u salami-haptic-login --no-pager -n 30 || :
    fi
    dmesg | grep -F 'salami-haptic-fixture:' || :
    rmmod salami_haptic_fixture 2>/dev/null || :
    systemctl --no-block poweroff
}
trap finish EXIT

insmod /fixture/salami_haptic_fixture.ko
device=
stage=udev
for attempt in {1..20}; do
    for node in /sys/class/input/event*; do
        if [[ $(<"$node/device/name") == qcom-spmi-haptics ]]; then
            device=/dev/input/${node##*/}
            break
        fi
    done
    if [[ -n $device ]] && udevadm info --query=property "$device" > /run/haptic-udev &&
        grep -qx 'FEEDBACKD_TYPE=vibra' /run/haptic-udev; then
        break
    fi
    sleep 0.5
done
test -n "$device"
grep -x 'ID_INPUT=1' /run/haptic-udev
grep -x 'FEEDBACKD_TYPE=vibra' /run/haptic-udev
grep -E '^TAGS=.*:uaccess:' /run/haptic-udev

stage=session
test -c /dev/tty1
systemd-run --unit=salami-haptic-login --wait --collect --uid=salami \
    -p PAMName=login -p TTYPath=/dev/tty1 -p StandardInput=tty \
    -p StandardOutput=journal+console -p StandardError=journal+console \
    /fixture/session.sh "$device"

stage=effects
dmesg | grep -F 'salami-haptic-fixture:' > /run/haptic-events
grep -q 'gain value=49152$' /run/haptic-events
test "$(grep -c 'effect id=.*duration_ms=7 magnitude=[1-9][0-9]* waveform=sine' /run/haptic-events)" = 1
test "$(grep -c 'effect id=.*duration_ms=12 magnitude=[1-9][0-9]* waveform=sine' /run/haptic-events)" = 1
test "$(grep -c 'playback id=.* value=1$' /run/haptic-events)" = 2
grep -Eq 'playback id=.* value=0$' /run/haptic-events
grep -Eq 'erase id=' /run/haptic-events
if runuser -u nobody -- test -w "$device"; then
    echo "Unrelated account unexpectedly writable: $device"
    exit 1
fi
echo 'Full and quiet feedback reached EV_FF; silent produced no play and an unrelated user had no write access'
