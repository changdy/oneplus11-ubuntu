#!/bin/busybox sh
set -eu
export PATH=/bin
stage=boot

finish() {
    result=$?
    trap - EXIT
    if [ "$result" -eq 0 ]; then
        echo SALAMI_HALL_IDENTIFY_QEMU_PASS
    else
        echo "SALAMI_HALL_IDENTIFY_QEMU_FAIL stage=$stage status=$result"
    fi
    poweroff -f
    sleep 20
}
trap finish EXIT

rail_counts() {
    checked=0
    for regulator in /sys/class/regulator/regulator.*; do
        name=$(cat "$regulator/name")
        case "$name" in
            qemu-hall-vdd|qemu-hall-vio)
                echo "$name=$(cat "$regulator/num_users")"
                checked=$((checked + 1))
                ;;
        esac
    done
    test "$checked" -eq 2
}

check_rails_released() {
    current=$(rail_counts)
    if [ "$current" != "$baseline" ]; then
        echo "Hall rails differ after $stage. Before $baseline. After $current"
        return 1
    fi
    echo "Hall rails returned to baseline after $stage ($current)"
}

check_addresses_released() {
    for address in 0018 0019 000c 000d; do
        test ! -e "/sys/bus/i2c/devices/$bus-$address"
    done
}

adapter_number() {
    for adapter in /sys/class/i2c-dev/i2c-*; do
        if [ "$(cat "$adapter/name")" = 'Salami QEMU hall fixture' ]; then
            echo "${adapter##*-}"
            return
        fi
    done
    return 1
}

check_pair() {
    bus=$(adapter_number)
    insmod /fixture/salami-hall-identify.ko
    test -L /sys/bus/platform/devices/hall-identify/driver
    check_rails_released
    check_addresses_released
    rmmod salami_hall_identify
    rmmod salami_hall_fixture
}

stage=baseline
baseline=$(rail_counts)
echo "Hall rails baseline ($baseline)"

stage=ist8801
insmod /fixture/salami_hall_fixture.ko
check_pair
dmesg | grep -F 'Identified Hall pair: IST8801'

stage=mxm1120
insmod /fixture/salami_hall_fixture.ko mxm1120=1
check_pair
dmesg | grep -F 'Identified Hall pair: MXM1120'

stage=single-chip
insmod /fixture/salami_hall_fixture.ko only_upper=1
bus=$(adapter_number)
insmod /fixture/salami-hall-identify.ko
test ! -L /sys/bus/platform/devices/hall-identify/driver
dmesg | grep -F 'Expected exactly one complete Hall pair'
check_rails_released
check_addresses_released
rmmod salami_hall_identify
rmmod salami_hall_fixture

stage=occupied-address
insmod /fixture/salami_hall_fixture.ko
bus=$(adapter_number)
echo dummy 0x19 > "/sys/bus/i2c/devices/i2c-$bus/new_device"
insmod /fixture/salami-hall-identify.ko
test ! -L /sys/bus/platform/devices/hall-identify/driver
dmesg | grep -F 'Cannot reserve Hall address 0x19'
check_rails_released
test -e "/sys/bus/i2c/devices/$bus-0019"
echo 0x19 > "/sys/bus/i2c/devices/i2c-$bus/delete_device"
check_addresses_released
rmmod salami_hall_identify
rmmod salami_hall_fixture
