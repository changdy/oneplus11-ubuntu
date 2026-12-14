#!/bin/bash
set -euo pipefail
finish() {
    status=$?
    trap - EXIT
    if [ "$status" -ne 0 ]; then
        echo "SALAMI_TORCH_PHOSH_UI_FAIL status=$status"
        for led in /sys/class/leds/white:flash{,-0}; do
            test ! -w "$led/brightness" || printf '0\n' > "$led/brightness"
        done
    fi
    if [ -f /fixture/slider-kind ]; then
        journalctl -b --user-unit=fbd-alert-slider.service --no-pager -n 25 || :
        rmmod ist8801_hall mxm1120_slider salami_hall_fixture 2>/dev/null || :
    fi
    if [ -f /fixture/setup-sensors-ui.sh ]; then
        journalctl -b -u iio-sensor-proxy.service -u salami-ssc-mock.service --no-pager -n 70 || :
        systemctl stop iio-sensor-proxy.service salami-ssc-mock.service || :
        rmmod fixture_backlight fixture_fastrpc 2>/dev/null || :
    fi
    dmesg | grep -F 'salami-haptic-fixture:' || :
    if [ -f /fixture/salami-torch-pmic.ko ]; then
        modprobe -r leds_qcom_flash || :
        rmmod salami_torch_pmic || :
    fi
    rmmod salami_haptic_fixture 2>/dev/null || :
    rmmod salami_torch_fixture 2>/dev/null || :
    systemctl --no-block poweroff
}
trap finish EXIT

enumeration=current
if [ -f /fixture/salami-torch-pmic.ko ]; then
    insmod /fixture/salami_torch_fixture.ko legacy_only=1
    insmod /fixture/salami-torch-pmic.ko
    modprobe leds_qcom_flash
    enumeration=pmic
else
    insmod /fixture/salami_torch_fixture.ko
fi
if [ -f /fixture/verify-phosh-haptic.py ]; then
    insmod /fixture/salami_haptic_fixture.ko
    udevadm settle --timeout=12
    haptic=
    for node in /sys/class/input/event*; do
        if [ "$(cat "$node/device/name")" = qcom-spmi-haptics ]; then
            haptic=/dev/input/${node##*/}
            break
        fi
    done
    test -n "$haptic"
    udevadm info --query=property "$haptic" | grep -E '^FEEDBACKD_TYPE=vibra$|^TAGS=.*:uaccess:'
    if runuser -u nobody -- test -w "$haptic"; then
        echo 'Haptic fixture unexpectedly writable outside the session'
        exit 1
    fi
fi
if [ -f /fixture/slider-kind ]; then
    /fixture/setup-slider-ui.sh
fi
if [ -f /fixture/setup-sensors-ui.sh ]; then
    /fixture/setup-sensors-ui.sh
fi
if [ -f /fixture/verify-phosh-snapshot.py ]; then
    modprobe system_heap
    modprobe vimc
    udevadm settle --timeout=15
    test -c /dev/media0
    test -c /dev/dma_heap/system
    if runuser -u nobody -- test -w /dev/media0; then
        echo 'Snapshot fixture media node unexpectedly writable outside the seat'
        exit 1
    fi
fi
udevadm settle --timeout=12
/usr/bin/python3 /fixture/enumerate.py "$enumeration"
systemd-run --unit=salami-torch-ui-login --wait --collect --uid=salami \
    -p PAMName=login -p TTYPath=/dev/tty1 -p StandardInput=tty \
    -p StandardOutput=journal+console -p StandardError=journal+console \
    /fixture/ui-session.sh
if [ -f /fixture/ssc-udev-autostart ]; then
    test "$(cat /run/salami-ssc-discovery-delay)" = 5
    echo 'SSC Phosh first discovery reply was delayed 5 seconds'
fi
