#!/bin/sh
set -eu
stage=setup

finish() {
    status=$?
    trap - EXIT
    if [ "$status" -eq 0 ]; then
        echo SALAMI_HAPTIC_PMIC_QEMU_PASS
    else
        echo "SALAMI_HAPTIC_PMIC_QEMU_FAIL stage=$stage status=$status"
        dmesg | tail -n 24
    fi
    poweroff -f
    sleep 10
}
trap finish EXIT

insmod /fixture/salami-haptic-pmic.ko
insmod /haptic/qcom-spmi-haptics.ko
device=/sys/bus/platform/devices/qcom-spmi-haptics
state=$device/playback_state
test -r "$state"
set -- "$device"/input/input*/event*
test "$#" -eq 1 && test -d "$1"
input=/dev/input/${1##*/}
test -c "$input"

stage=automatic-stop
/haptic/read-haptic-playback "$input" "$state"
sleep 1.3
idle=$(cat "$state")
printf 'Haptics after runtime suspend %s\n' "$idle"
case "$idle" in 'enable=0x00 play=0x00 '*) ;; *) exit 1 ;; esac

stage=failed-hardware-start
fault=/sys/module/salami_haptic_pmic/parameters/fail_play
printf 'Y\n' > "$fault"
if /haptic/read-haptic-playback "$input" "$state" > /run/haptic-fault.txt 2>&1; then
    exit 1
fi
cat /run/haptic-fault.txt
grep -Fxq 'Haptics request produced no active register readback' /run/haptic-fault.txt
grep -Fq 'play=0x00' "$state"

stage=recovery
printf 'N\n' > "$fault"
/haptic/read-haptic-playback "$input" "$state"
rmmod qcom_spmi_haptics
test ! -e "$state"
rmmod salami_haptic_pmic
test ! -e "$device"
