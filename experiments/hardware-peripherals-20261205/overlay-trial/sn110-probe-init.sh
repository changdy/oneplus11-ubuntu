#!/bin/busybox sh
set -eu
export PATH=/bin
stage=boot

finish() {
    status=$?
    trap - EXIT
    if [ "$status" -eq 0 ]; then
        echo SALAMI_NFC_PROBE_QEMU_PASS
    else
        echo "SALAMI_NFC_PROBE_QEMU_FAIL stage=$stage status=$status"
    fi
    poweroff -f
    sleep 20
}
trap finish EXIT

. /nci/nfc-probe-controller.sh
insmod /nci/sn110_test_adapter.ko
controls=/sys/module/sn110_test_adapter/parameters
client=/sys/bus/i2c/devices/42-0028

run_probe() {
    status=0
    nfc_probe_controller "$client" 3 > /run/nfc-test.txt 2>&1 || status=$?
    cat /run/nfc-test.txt
    test "$status" -eq 0
    grep -Fxq 'NFC initiator polling acknowledged' /run/nfc-test.txt
    grep -Fxq 'NFC power cycle repeated successfully' /run/nfc-test.txt
    grep -Fxq 'NFC modules unloaded' /run/nfc-test.txt
    test ! -L "$client/driver"
    test "$(cat "$controls/status")" = "0 1 0 $1"
}

stage=no-target
run_probe 4
grep -Fxq 'NFC polling window ended without a target' /run/nfc-test.txt

stage=target
echo Y > "$controls/tag_present"
run_probe 8
grep -Fxq 'NFC target detected' /run/nfc-test.txt
rmmod sn110_test_adapter
if [ -r /fixture/sn110-transport-init.sh ]; then
    echo SALAMI_NFC_PROBE_QEMU_PASS
    exec /bin/sh /fixture/sn110-transport-init.sh
fi
