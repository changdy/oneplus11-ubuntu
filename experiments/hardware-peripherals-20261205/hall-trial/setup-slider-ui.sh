#!/bin/bash
set -euo pipefail

kind=$(cat /fixture/slider-kind)
case "$kind" in
    ist8801) insmod /fixture/salami_hall_fixture.ko position=0; expected=IST8801 ;;
    mxm1120) insmod /fixture/salami_hall_fixture.ko position=0 mxm1120=1; expected=MXM1120 ;;
    *) exit 2 ;;
esac
insmod /fixture/salami-hall-identify.ko
pair=$(cat /sys/bus/platform/devices/hall-identify/pair)
test "$pair" = "$expected"
rmmod salami_hall_identify
case "$pair" in
    IST8801) insmod /fixture/ist8801-hall.ko ;;
    MXM1120) insmod /fixture/mxm1120-slider.ko ;;
esac
printf 'Graphical slider fixture selected %s\n' "$pair"

chown salami /sys/module/salami_hall_fixture/parameters/position
udevadm settle --timeout=12
for attempt in {1..12}; do
    for node in /sys/class/input/event*; do
        if [ "$(cat "$node/device/name")" = 'Alert slider' ]; then
            device=/dev/input/${node##*/}
            if udevadm info --query=property "$device" > /run/slider-properties &&
               grep -Fxq FEEDBACKD_TYPE=alert-slider /run/slider-properties &&
               grep -Eq '^TAGS=.*:uaccess:' /run/slider-properties; then
                grep -E '^FEEDBACKD_TYPE=alert-slider$|^TAGS=.*:uaccess:' /run/slider-properties
                printf '%s\n' "$device" > /run/salami-slider-device
                exit 0
            fi
        fi
    done
    sleep 0.5
done
echo 'The simulated Hall driver did not produce a tagged event device'
exit 1
