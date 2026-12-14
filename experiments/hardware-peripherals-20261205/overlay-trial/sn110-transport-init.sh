#!/bin/busybox sh
set -eu
export PATH=/bin
stage=boot

finish() {
    status=$?
    trap - EXIT
    if [ "$status" -eq 0 ]; then
        echo SALAMI_SN110_TRANSPORT_QEMU_PASS
    else
        echo "SALAMI_SN110_TRANSPORT_QEMU_FAIL stage=$stage status=$status"
    fi
    poweroff -f
    sleep 20
}
trap finish EXIT

test -d /proc/1 || mount -t proc proc /proc
test -d /sys/bus || mount -t sysfs sysfs /sys
stage=probe
for module in rfkill nfc nci sn110_test_adapter nxp-nci nxp-nci_i2c; do
    insmod "/nci/$module.ko"
done
test -L /sys/bus/i2c/devices/42-0028/driver
test -e /sys/class/nfc/nfc0
controls=/sys/module/sn110_test_adapter/parameters

check_status() {
    read -r actual_ven actual_masked actual_reads actual_resets < "$controls/status"
    echo "NXP $stage VEN=$actual_ven masked=$actual_masked empty-reads=$actual_reads reset-responses=$actual_resets"
    test "$actual_ven $actual_masked $actual_reads $actual_resets" = "$*"
}

nfctool() {
    /nci/ld.so --library-path /nci/lib /nci/nfctool -d nfc0 "$@"
}

stage=cold
echo 12 > "$controls/inject_empty"
sleep 1
check_status 0 1 0 0

stage=enable
nfctool --enable
check_status 1 0 0 1

stage=empty-limit
echo 12 > "$controls/inject_empty"
for attempt in 1 2 3 4 5 6 7 8 9 10; do
    read -r ven masked reads resets < "$controls/status"
    if [ "$masked $reads" = '1 8' ]; then
        break
    fi
    /bin/busybox sleep 1
done
check_status 1 1 8 1
echo 12 > "$controls/inject_empty"
sleep 1
check_status 1 1 8 1
dmesg | grep -F 'IRQ masked after I2C read error -6'

stage=fault-disable
echo "NXP begin $stage"
read -r start _ < /proc/uptime
nfctool --disable
read -r finish_time _ < /proc/uptime
/bin/busybox awk -v start="$start" -v stop="$finish_time" 'BEGIN {
    printf "NXP fault-disable duration-ms=%.0f\n", (stop - start) * 1000
}'
check_status 0 1 8 1

stage=re-enable
nfctool --enable
check_status 1 0 8 2

stage=unload-active
echo "NXP begin $stage"
rmmod nxp_nci_i2c
test ! -e /sys/class/nfc/nfc0
test ! -L /sys/bus/i2c/devices/42-0028/driver
check_status 0 1 8 3

stage=rebind-cold
insmod /nci/nxp-nci_i2c.ko
test -L /sys/bus/i2c/devices/42-0028/driver
test -e /sys/class/nfc/nfc1 || test -e /sys/class/nfc/nfc0
echo 12 > "$controls/inject_empty"
sleep 1
check_status 0 1 8 3

stage=unload-cold
rmmod nxp_nci_i2c
test ! -L /sys/bus/i2c/devices/42-0028/driver
check_status 0 1 8 3
rmmod sn110_test_adapter
test ! -e /sys/bus/i2c/devices/42-0028
