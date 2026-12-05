#!/bin/sh
# Record host-mode events in RAM so they are available when USB NCM reconnects.
set -eu
cd /run/evidence
echo 'salami: recording USB host and ADSP state in RAM' > /dev/kmsg

controller=
usb_pm_pending=0
if [ -x /bin/salami-usb-keep-awake ]; then
    if grep -Fxq oneplus,salami compatible.txt; then
        controller=/sys/bus/platform/devices/a600000.usb
        usb_pm_pending=1
    else
        echo 'salami: USB keep-awake skipped on non-Salami hardware' > /dev/kmsg
    fi
fi

while :; do
    if [ "$usb_pm_pending" -eq 1 ] && [ -L "$controller/driver" ] &&
        [ -e "$controller/power/control" ]; then
        usb_pm_pending=0
        /bin/salami-usb-keep-awake "$controller" > /dev/kmsg || true
    fi
    {
        set -- /sys/class/remoteproc/*/firmware /sys/class/remoteproc/*/state \
            /sys/bus/rpmsg/devices/*/name /sys/class/usb_role/*/role \
            /sys/class/typec/port*/data_role /sys/class/typec/port*/power_role
        if [ -n "$controller" ]; then
            set -- "$@" "$controller"/power/control "$controller"/power/runtime_status \
                "$controller"/power/runtime_suspended_time /sys/class/typec/port*/orientation \
                /sys/bus/usb/devices/[0-9]*-*/idVendor /sys/bus/usb/devices/[0-9]*-*/idProduct \
                /sys/bus/usb/devices/[0-9]*-*/speed
        fi
        for attr do
            value=$(cat "$attr" 2>/dev/null) || continue
            printf '%s=%s\n' "$attr" "$value"
        done
        for node in /sys/class/block/*; do
            path=$(readlink -f "$node") || continue
            case "$path" in
                */usb[0-9]*/*)
                    [ -e "$node/uevent" ] || continue
                    printf '%s\n' "$path"
                    grep -E '^(DEVTYPE|PARTNAME)=' "$node/uevent" || true
                    ;;
            esac
        done
    } > usb-state.next
    if ! cmp -s usb-state.next usb-state.txt; then
        read -r uptime _ < /proc/uptime
        {
            printf '[%s seconds]\n' "$uptime"
            cat usb-state.next
        } >> usb-events.txt
    fi
    mv -f usb-state.next usb-state.txt
    dmesg > dmesg.next
    mv -f dmesg.next dmesg.txt
    sleep 2
done
