#!/bin/sh
set -eu
trap 'echo SALAMI_CAMERA_QEMU_FAIL; poweroff -fn' EXIT
test -e /proc/device-tree/salami-virtual-camera
case=$(cat scenario)
loaded=
while read -r file name; do
    insmod "modules/$file"
    test -d "/sys/module/$name"
    loaded="$name $loaded"
done < modules/order
case "$case" in
    s5k3p9) id=0x3109; addr=10 ;;
    imx581) id=0x0581; addr=1a ;;
    imx709) id=0x0709; addr=1a ;;
    *) id=; addr=10 ;;
esac
if [ -n "$id" ]; then
    insmod modules/id-adapter.ko aux="$id"
else
    insmod modules/id-adapter.ko
fi
set -- /sys/bus/i2c/devices/*-00"$addr"
test "$#" -eq 1 && test -d "$1" && test ! -L "$1/driver"
device=$1
case "$case" in
    s5k3p9|imx581|imx709)
        dmesg | grep -F 'virtual aux ID register returned 0x0891'
        echo "$id" > /sys/module/id_adapter/parameters/chip_id
        basename "$device" > /sys/bus/i2c/drivers/phb110-aux/bind
        test "$(readlink -f "$device/driver")" = /sys/bus/i2c/drivers/phb110-aux
        for n in 1 2; do
            echo 1 > /sys/bus/platform/devices/salami-virtual-camera/exercise
            echo "PASS virtual $case cycle $n RAW10, ID, mode failure, exposure, gain and stop"
        done
        test "$(dmesg | grep -c 'failed mode write prevented STREAMON')" = 2
        test "$(dmesg | grep -c 'PASS virtual restore exposure and gain after late timeout')" = 2
        test "$(dmesg | grep -c "$case stop=0 rails=0")" = 2
        ;;
    no-vaf|wrong-trios)
        if dmesg | grep -Fq 'virtual IMX890 ID register returned'; then exit 1; fi
        if [ "$case" = no-vaf ]; then
            dmesg | grep -F 'missing cam_vaf supply'
        else
            dmesg | grep -F 'Invalid number of trios'
        fi
        ;;
    stream)
        insmod modules/receiver.ko
        rmmod receiver
        if [ -e /sys/module/qcom_camss/parameters/salami_native_band ]; then
            insmod modules/receiver.ko salami_native_band=1
            rmmod receiver
        fi
        dmesg | grep -F 'virtual IMX890 ID register returned 0x0891'
        echo 0x0890 > /sys/module/id_adapter/parameters/chip_id
        basename "$device" > /sys/bus/i2c/drivers/imx890/bind
        test "$(readlink -f "$device/driver")" = /sys/bus/i2c/drivers/imx890
        dmesg | grep -F 'virtual IMX890 ID register returned 0x0890'
        for n in 1 2; do
            sleep 2
            test "$(cat "$device/power/runtime_status")" = suspended
            echo 1 > /sys/bus/platform/devices/salami-virtual-camera/exercise
            echo "PASS virtual IMX890 cycle $n RAW10 4096x3072, pattern 2/0, exposure 100/3400, gain 128, stop"
        done
        sleep 2
        test "$(cat "$device/power/runtime_status")" = suspended
        test "$(dmesg | grep -c 'failed mode write prevented STREAMON')" = 2
        ;;
    *) exit 1 ;;
esac
rmmod id_adapter
test ! -e "$device"
for name in $loaded; do
    rmmod "$name"
    test ! -d "/sys/module/$name"
done
echo "SALAMI_CAMERA_QEMU_PASS $case"
trap - EXIT
poweroff -fn
sleep 30
