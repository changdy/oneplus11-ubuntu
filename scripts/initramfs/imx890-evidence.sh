#!/bin/sh
set -eu
umask 077

cci=/sys/bus/platform/devices/ac15000.cci
target=/sys/firmware/devicetree/base/soc@0/cci@ac15000/i2c-bus@0/camera@1a
report=/run/evidence/imx890.txt
. /camera/imx890-probe-sensor.sh

capture() (
    if ! tr '\000' '\n' < /proc/device-tree/compatible | grep -Fxq oneplus,salami; then
        printf 'IMX890 capture skipped on non-Salami hardware\n'
        exit 0
    fi
    if [ ! -d "$target" ] || [ ! -d "$cci" ] || [ -L "$cci/driver" ]; then
        printf 'PHB110 CCI or IMX890 node missing, or CCI already bound\n'
        exit 1
    fi

    cleanup_cci() {
        result=$?
        trap - EXIT
        if ! rmmod i2c_qcom_cci || [ -L "$cci/driver" ]; then
            printf 'PHB110 CCI did not unload cleanly\n'
            exit 1
        fi
        printf 'PHB110 CCI unbound and module unloaded\n'
        exit "$result"
    }
    insmod /camera/i2c-qcom-cci.ko || exit 1
    trap cleanup_cci EXIT

    for attempt in 1 2 3 4 5 6 7 8 9 10 11 12; do
        for client in /sys/bus/i2c/devices/*-001a; do
            node=$(readlink -f "$client/of_node") || continue
            if [ "$node" = "$target" ]; then
                printf 'PHB110 CCI enumerated sensor client %s\n' "${client##*/}"
                imx890_probe_sensor "$client"
                exit $?
            fi
        done
        sleep 1
    done
    dmesg | grep -F 'ac15000.cci:' || :
    printf 'PHB110 CCI did not enumerate the IMX890 client\n'
    exit 1
)

status=0
capture > "$report.tmp" 2>&1 || status=$?
printf 'IMX890 capture status %s\n' "$status" >> "$report.tmp"
mv "$report.tmp" "$report"
while IFS= read -r line; do printf 'salami: %s\n' "$line" > /dev/kmsg; done < "$report"
exit "$status"
