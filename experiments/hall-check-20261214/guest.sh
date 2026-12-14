#!/bin/bash
set -euo pipefail
trap 'echo "Hall fixture failed $LINENO: $BASH_COMMAND"; journalctl -u salami-hall-slider.service --no-pager -n60; dmesg | tail -50' ERR
insmod /fixture/hall-runtime-host-fixture.ko
insmod /fixture/salami_hall_test_rpmh.ko
insmod /fixture/salami_hall_fixture.ko position=0 mxm1120=1
dpkg -i /fixture/hall.deb
udevadm control --reload
systemctl daemon-reload
systemctl enable salami-hall-slider.service
systemctl start salami-hall-slider.service
test ! -e /sys/module/salami_hall_runtime_overlay
test ! -e /run/salami-hall-slider/driver
echo 'PASS foreign kernel skipped'
sha256sum /sys/kernel/notes > /usr/lib/salami/hall-slider/kernel.sha256
systemctl start salami-hall-slider.service
systemctl is-active --quiet salami-hall-slider.service
test "$(cat /run/salami-hall-slider/driver)" = mxm1120_slider
test -c /dev/input/salami-alert-slider
systemctl stop salami-hall-slider.service
test ! -d /sys/module/mxm1120_slider
test ! -d /sys/module/salami_hall_runtime_overlay
test ! -e /run/salami-hall-slider/driver
test "$(tr -d '\000' </sys/firmware/devicetree/base/soc@0/geniqup@8c0000/i2c@884000/status)" = disabled
echo 'PASS service stopped, driver removed, I2C disabled'
systemctl start salami-hall-slider.service
test -c /dev/input/salami-alert-slider
test "$(cat /run/salami-hall-slider/driver)" = mxm1120_slider
journalctl -b -u salami-hall-slider.service --no-pager -n 28
echo 'Graphical slider fixture selected MXM1120'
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
