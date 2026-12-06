#!/bin/sh
set -eu
umask 077
report=/run/evidence/nfc.txt
target=/sys/firmware/devicetree/base/soc@0/geniqup@ac0000/i2c@a80000/nfc@28
. /nci/nfc-probe-controller.sh

capture() {
    if ! tr '\000' '\n' < /proc/device-tree/compatible | grep -Fxq oneplus,salami; then
        printf 'NFC capture skipped on non-Salami hardware\n'
        return 0
    fi
    for attempt in 1 2 3 4 5 6 7 8 9 10 11 12; do
        for client in /sys/bus/i2c/devices/*-0028; do
            node=$(readlink -f "$client/of_node") || continue
            if [ "$node" = "$target" ]; then
                nfc_probe_controller "$client" 20
                return
            fi
        done
        sleep 1
    done
    printf 'PHB110 NFC I2C node did not enumerate\n'
    return 1
}

status=0
capture > "$report.tmp" 2>&1 || status=$?
printf 'NFC capture status %s\n' "$status" >> "$report.tmp"
mv "$report.tmp" "$report"
while IFS= read -r line; do printf 'salami: %s\n' "$line" > /dev/kmsg; done < "$report"
exit "$status"
