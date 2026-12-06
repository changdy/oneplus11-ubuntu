#!/bin/sh

imx890_probe_sensor() (
    client=$1
    if [ ! -d "$client" ] || [ -L "$client/driver" ]; then
        printf 'IMX890 client is missing or already bound\n'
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
        if [ -L "$client/driver" ]; then
            printf 'IMX890 client remained bound\n'
            result=1
        fi
        if [ -n "$loaded" ] && [ "$result" -eq 0 ]; then
            printf 'IMX890 client unbound and media modules unloaded\n'
        fi
        exit "$result"
    }
    trap cleanup EXIT

    for file in mc videodev v4l2-async v4l2-fwnode v4l2-cci imx890; do
        module=$(printf '%s' "$file" | tr '-' '_')
        if [ -d "/sys/module/$module" ]; then
            printf 'Camera module %s was already loaded\n' "$module"
            exit 1
        fi
        insmod "/camera/$file.ko" || exit 1
        loaded="$module $loaded"
    done

    for attempt in 1 2 3 4 5 6; do
        [ ! -L "$client/driver" ] || break
        sleep 1
    done
    dmesg | grep -F "imx890 ${client##*/}:" || :
    driver=$(readlink -f "$client/driver") || exit 1
    if [ "$driver" != /sys/bus/i2c/drivers/imx890 ]; then
        printf 'IMX890 chip identification did not bind the sensor\n'
        exit 1
    fi
    printf 'IMX890 ID 0x0890 confirmed by driver binding\n'

    for attempt in 1 2 3 4 5 6; do
        runtime=$(cat "$client/power/runtime_status") || exit 1
        if [ "$runtime" = suspended ]; then
            printf 'IMX890 runtime status suspended after identification\n'
            exit 0
        fi
        sleep 1
    done
    printf 'IMX890 runtime status %s after identification\n' "$runtime"
    exit 1
)
