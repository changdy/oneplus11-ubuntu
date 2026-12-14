#!/bin/sh
set -eu
export PATH=/bin:/sbin
stage=setup

finish() {
    status=$?
    trap - EXIT
    if [ "$status" -eq 0 ]; then
        echo SALAMI_SN110_FIELD_NDEF_QEMU_PASS
    else
        echo "SALAMI_SN110_FIELD_NDEF_QEMU_FAIL stage=$stage status=$status"
    fi
    poweroff -f
    sleep 10
}
trap finish EXIT

insmod /fixture/sn110_test_adapter.ko
. /nci/nfc-probe-controller.sh
client=/sys/bus/i2c/devices/42-0028
controls=/sys/module/sn110_test_adapter/parameters

run_probe() {
    status=0
    nfc_probe_controller "$client" "$1" > /run/nfc-test.txt 2>&1 || status=$?
    cat /run/nfc-test.txt
    printf 'NFC probe exit=%s, mock status=%s, NDEF reads=%s\n' \
        "$status" "$(cat "$controls/status")" "$(cat "$controls/ndef_reads")"
    phase=$stage
    stage=$phase/probe-logs
    test "$status" -eq 0
    grep -Fxq 'NFC initiator polling acknowledged' /run/nfc-test.txt
    grep -Fxq 'NFC radio off after releasing tags' /run/nfc-test.txt
    grep -Fxq 'NFC modules unloaded' /run/nfc-test.txt
    if grep -Fq 'Salami NFC test' /run/nfc-test.txt; then exit 1; fi
    stage=$phase/unbound
    test ! -L "$client/driver"
    set -- $(cat "$controls/status")
    test "$1 $2 $3" = '0 1 0'
    stage=$phase/private-bus-released
    set -- /run/salami-nfc-ndef.*
    test ! -e "$1"
    stage=$phase
}

stage=no-target
run_probe 3
grep -Fxq 'NFC polling window ended without a target' /run/nfc-test.txt
test "$(cat "$controls/ndef_reads")" -eq 0

stage=target
echo Y > "$controls/tag_present"
for cycle in 1 2; do
    run_probe 6
    grep -Fxq 'NFC NDEF record decoded' /run/nfc-test.txt
    test "$(cat "$controls/ndef_reads")" -eq "$cycle"
done
rmmod sn110_test_adapter
test ! -e "$client"
