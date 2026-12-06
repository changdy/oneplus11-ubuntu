#!/bin/sh
set -eu
umask 077

report=/run/evidence/haptic.txt
capture() (
    if ! tr '\000' '\n' < /proc/device-tree/compatible | grep -Fxq oneplus,salami; then
        printf 'Haptic capture skipped on non-Salami hardware\n'
        exit 0
    fi
    if [ -d /sys/module/qcom_spmi_haptics ]; then
        printf 'Haptics driver already loaded\n'
        exit 1
    fi
    insmod /haptic/qcom-spmi-haptics.ko || exit 1
    cleanup() {
        result=${1:-$?}
        trap - EXIT
        if rmmod qcom_spmi_haptics; then
            printf 'Haptics driver unloaded\n'
        else
            printf 'Haptics driver did not unload\n'
            result=1
        fi
        exit "$result"
    }
    trap cleanup EXIT
    trap 'exit 1' HUP INT TERM

    for attempt in 1 2 3 4 5 6 7 8; do
        for match in /sys/bus/platform/drivers/qcom-spmi-haptics/*; do
            [ -r "$match/playback_state" ] && [ -r "$match/of_node/compatible" ] || continue
            if ! tr '\000' '\n' < "$match/of_node/compatible" | grep -Fxq qcom,pm8550b-haptics; then
                continue
            fi
            device=$(readlink -f "$match") || continue
            for event in /sys/class/input/event*; do
                input=$(readlink -f "$event") || continue
                case "$input" in "$device"/*) ;; *) continue ;; esac
                node=/dev/input/${event##*/}
                [ -c "$node" ] || continue
                result=0
                /bin/busybox timeout -k 1 5 /haptic/read-haptic-playback "$node" "$match/playback_state" || result=$?
                cleanup "$result"
            done
        done
        sleep 1
    done
    printf 'PHB110 haptics input and PMIC readback did not appear\n'
    cleanup 1
)

status=0
capture > "$report.tmp" 2>&1 || status=$?
printf 'Haptic capture status %s\n' "$status" >> "$report.tmp"
mv "$report.tmp" "$report"
while IFS= read -r line; do printf 'salami: %s\n' "$line" > /dev/kmsg; done < "$report"
exit "$status"
