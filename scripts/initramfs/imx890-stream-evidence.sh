#!/bin/sh
set -eu
export LC_ALL=C
umask 077

cci=/sys/bus/platform/devices/ac15000.cci
isp=/sys/bus/platform/devices/acb7000.isp
target=/sys/firmware/devicetree/base/soc@0/cci@ac15000/i2c-bus@0/camera@1a
report=/run/evidence/imx890-stream.txt
. /camera/imx890-capture-frame.sh

camera_media() { /camera/media-ctl "$@"; }
camera_v4l2() { /camera/v4l2-ctl "$@"; }
camera_read_frame() {
    timeout -k 2 12 /camera/v4l2-ctl -d "$1" --stream-mmap=4 --stream-poll \
        --stream-skip=2 --stream-count=1 --stream-to="$2" --verbose
}

capture() (
    if ! tr '\000' '\n' < /proc/device-tree/compatible | grep -Fxq oneplus,salami; then
        printf 'IMX890 stream capture skipped on non-Salami hardware\n'
        exit 0
    fi
    if [ ! -d "$target" ] || [ ! -d "$cci" ] || [ ! -d "$isp" ] ||
        [ -L "$cci/driver" ] || [ -L "$isp/driver" ]; then
        printf 'PHB110 camera nodes missing or already in use\n'
        exit 1
    fi

    loaded=
    cleanup() {
        result=$?
        trap - EXIT
        for module in $loaded; do
            if ! rmmod "$module"; then
                printf 'Could not unload camera module %s\n' "$module"
                result=1
            fi
        done
        if [ -L "$cci/driver" ] || [ -L "$isp/driver" ]; then
            printf 'PHB110 camera platform driver remained bound\n'
            result=1
        else
            printf 'PHB110 camera platform drivers unbound\n'
        fi
        exit "$result"
    }
    trap cleanup EXIT
    while read -r file module; do
        if [ -d "/sys/module/$module" ]; then
            printf 'Camera module %s was already loaded\n' "$module"
            exit 1
        fi
        insmod "/camera/$file" || exit 1
        loaded="$module $loaded"
    done < /camera/stream-modules

    isp_path=$(readlink -f "$isp") || exit 1
    for attempt in 1 2 3 4 5 6 7 8 9 10 11 12; do
        for client in /sys/bus/i2c/devices/*-001a; do
            [ "$(readlink -f "$client/of_node")" = "$target" ] || continue
            [ "$(readlink -f "$client/driver")" = /sys/bus/i2c/drivers/imx890 ] || continue
            for entry in /sys/class/media/media*; do
                [ "$(readlink -f "$entry/device")" = "$isp_path" ] || continue
                media=/dev/${entry##*/}
                [ -c "$media" ] || continue
                camera_media -d "$media" -p || exit 1
                imx890_capture_frame "$media" "imx890 ${client##*/}"
                exit $?
            done
        done
        sleep 1
    done
    dmesg | grep -E 'ac15000.cci:|acb7000.isp:|imx890 .*001a:' || :
    printf 'PHB110 IMX890 and CAMSS did not register a media graph\n'
    exit 1
)

status=0
capture > "$report.tmp" 2>&1 || status=$?
printf 'IMX890 stream capture status %s\n' "$status" >> "$report.tmp"
mv "$report.tmp" "$report"
tail -n 10 "$report" | while IFS= read -r line; do printf 'salami: %s\n' "$line" > /dev/kmsg; done
exit "$status"
