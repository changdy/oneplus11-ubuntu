#!/bin/sh
set -eu
umask 077

report=/run/evidence/hall-id.txt
module=/lib/salami-hall-identify.ko
driver=/sys/bus/platform/devices/hall-identify/driver

note() {
    printf 'salami: Hall %s\n' "$*" > /dev/kmsg
    printf 'salami: Hall %s\n' "$*"
}

capture() (
    if ! tr '\000' '\n' < /proc/device-tree/compatible | grep -Fxq oneplus,salami; then
        note 'identification skipped on non-Salami hardware'
        exit 0
    fi
    if [ ! -d /sys/firmware/devicetree/base/hall-identify ]; then
        note 'identification node is missing'
        exit 1
    fi

    insmod "$module" || exit 1
    trap 'rmmod salami_hall_identify || note "could not unload the identification module"' EXIT
    for attempt in 1 2 3 4 5 6 7 8 9 10 11 12; do
        [ ! -L "$driver" ] || break
        sleep 1
    done
    dmesg | grep -F 'salami-hall-identify hall-identify:' || :
    if [ ! -L "$driver" ]; then
        note 'identification did not find a complete pair'
        exit 1
    fi
    rmmod salami_hall_identify || exit 1
    trap - EXIT
    note 'identification complete and module unloaded'
)

result=0
capture > "$report.tmp" 2>&1 || result=$?
mv "$report.tmp" "$report"
exit "$result"
