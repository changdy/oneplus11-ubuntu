#!/bin/busybox sh
set -eu
export PATH=/bin

finish() {
    status=$?
    trap - EXIT
    if [ "$status" -eq 0 ]; then
        echo 'SALAMI_HALL_QEMU_PASS'
    else
        echo "SALAMI_HALL_QEMU_FAIL stage=$stage status=$status"
    fi
    poweroff -f
    sleep 30
}
trap finish EXIT

slider_event() {
    for event in /sys/class/input/event*; do
        if [ -r "$event/device/name" ] && [ "$(cat "$event/device/name")" = 'Alert slider' ]; then
            printf '/dev/input/%s\n' "${event##*/}"
            return 0
        fi
    done
    return 1
}

read_chip_id() {
    for adapter in /sys/class/i2c-dev/i2c-*; do
        if [ "$(cat "$adapter/name")" = 'Salami QEMU hall fixture' ]; then
            /fixture/read-chip-id "${adapter##*-}"
            return
        fi
    done
    return 1
}

stage=read-mxm1120-chip-id
insmod /fixture/salami_hall_fixture.ko mxm1120=1
read_chip_id > /run/hall-id.log
cat /run/hall-id.log
grep -qx 'Identified Hall pair: MXM1120' /run/hall-id.log

if [ -e /fixture/mxm1120-mode ]; then
    parameters=/sys/module/salami_hall_fixture/parameters
    stage=mxm1120-install
    insmod /fixture/mxm1120-slider.ko
    event=$(slider_event)
    test "$(cat "$parameters/sampling")" = '0 0'

    stage=mxm1120-three-profiles
    /fixture/verify-input "$event" "$parameters/position"
    test "$(cat "$parameters/sampling")" = '0 0'
    echo 'MXM1120 both converters and IRQ sources stopped on close'

    stage=mxm1120-detach-open-reader
    /fixture/verify-input "$event" wait-remove > /run/slider-reader.log &
    reader=$!
    for wait_step in 1 2 3; do
        if grep -q 'reader ready' /run/slider-reader.log; then
            break
        fi
        sleep 1
    done
    grep -q 'reader ready' /run/slider-reader.log
    test "$(cat "$parameters/sampling")" = '3 3'
    rmmod salami_hall_fixture
    wait "$reader"
    cat /run/slider-reader.log
    if slider_event; then exit 9; fi

    stage=mxm1120-single-chip
    insmod /fixture/salami_hall_fixture.ko mxm1120=1 only_upper=1
    event=$(slider_event)
    open_status=0
    /fixture/verify-input "$event" "$parameters/position" || open_status=$?
    test "$open_status" -eq 3
    test "$(cat "$parameters/sampling")" = '0 0'
    rmmod salami_hall_fixture
    echo 'MXM1120 one responding chip cannot open the slider'

    stage=mxm1120-rebind
    insmod /fixture/salami_hall_fixture.ko mxm1120=1
    /fixture/verify-input "$(slider_event)" "$parameters/position"
    rmmod mxm1120_slider
    test "$(cat "$parameters/sampling")" = '0 0'
    if slider_event; then exit 11; fi
    rmmod salami_hall_fixture
    exit 0
fi

rmmod salami_hall_fixture

stage=read-ist8801-chip-id
insmod /fixture/salami_hall_fixture.ko
read_chip_id > /run/hall-id.log
cat /run/hall-id.log
grep -qx 'Identified Hall pair: IST8801' /run/hall-id.log
stage=module-install
insmod /fixture/ist8801-hall.ko
parameter=/sys/module/salami_hall_fixture/parameters/position

stage=three-profiles
event=$(slider_event)
/fixture/verify-input "$event" "$parameter"

stage=detach-with-open-reader
/fixture/verify-input "$event" wait-remove > /run/slider-reader.log &
reader=$!
for wait_step in 1 2 3; do
    if grep -q 'reader ready' /run/slider-reader.log; then
        break
    fi
    sleep 1
done
grep -q 'reader ready' /run/slider-reader.log
rmmod salami_hall_fixture
wait "$reader"
cat /run/slider-reader.log
if slider_event; then exit 9; fi

stage=single-chip
insmod /fixture/salami_hall_fixture.ko only_upper=1
if slider_event; then exit 10; fi
rmmod salami_hall_fixture
echo 'single responding Hall sensor did not register a slider'

stage=rebind
insmod /fixture/salami_hall_fixture.ko
/fixture/verify-input "$(slider_event)" "$parameter"
rmmod salami_hall_fixture
rmmod ist8801_hall
if slider_event; then exit 11; fi
