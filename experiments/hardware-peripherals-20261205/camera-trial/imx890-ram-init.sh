#!/bin/sh
set -eu

stage=prepare
finish() {
    status=$?
    trap - EXIT
    if [ "$status" -eq 0 ]; then
        printf 'SALAMI_IMX890_PROBE_QEMU_PASS\n'
    else
        printf 'SALAMI_IMX890_PROBE_QEMU_FAIL stage=%s status=%s\n' "$stage" "$status"
    fi
    poweroff -f
    sleep 30
}
trap finish EXIT
. /camera/imx890-probe-sensor.sh

stage=cci-module-abi
insmod /camera/i2c-qcom-cci.ko
test -d /sys/module/i2c_qcom_cci
rmmod i2c_qcom_cci
test ! -d /sys/module/i2c_qcom_cci

stage=fixture
insmod /fixture/imx890_fixture.ko
set -- /sys/bus/i2c/devices/*-001a
test "$#" -eq 1 && test -d "$1"
client=$1
for regulator in /sys/class/regulator/regulator.*; do
    [ "$(cat "$regulator/name")" != imx890-fixture-supply ] || break
done
test -r "$regulator/num_users"
baseline=$(cat "$regulator/num_users")

check_restored() {
    test ! -L "$client/driver"
    test "$(cat "$regulator/num_users")" = "$baseline"
    for module in imx890 v4l2_cci v4l2_fwnode v4l2_async videodev mc; do
        test ! -d "/sys/module/$module"
    done
}

stage=reject-wrong-id
if imx890_probe_sensor "$client"; then
    printf 'Unexpected IMX890 acceptance of wrong chip ID\n'
    exit 1
fi
dmesg | grep -F 'chip id mismatch: 890!=891'
check_restored

stage=identify-twice
printf '0x0890\n' > /sys/module/imx890_fixture/parameters/chip_id
for attempt in 1 2; do
    imx890_probe_sensor "$client"
    check_restored
    printf 'Identification cycle %s restored the fixture regulator reference count\n' "$attempt"
done
test "$(dmesg | grep -Fc 'virtual IMX890 ID register returned 0x0890')" -eq 2

stage=fixture-unload
rmmod imx890_fixture
test ! -e "$client"
