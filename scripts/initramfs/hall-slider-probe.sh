#!/bin/sh

hall_probe_slider() {
    hall_slider_session /hall "$1" '' "$2"
}

hall_slider_session() (
    modules_dir=$1
    observe_seconds=$2
    driver_state=$3
    if [ "$#" -eq 4 ]; then
        exec > "$4" 2>&1
    fi
    selector=/sys/bus/platform/devices/hall-identify
    identify_loaded=0
    slider_module=
    loaded_driver=

    cleanup() {
        status=$?
        trap - EXIT
        if [ -n "$slider_module" ]; then
            if rmmod "$slider_module" && [ ! -d "/sys/bus/i2c/drivers/$loaded_driver" ]; then
                printf 'Hall slider driver unloaded\n'
            else
                printf 'Hall slider driver did not unload cleanly\n'
                status=1
            fi
        fi
        if [ "$identify_loaded" -eq 1 ] && ! rmmod salami_hall_identify; then
            printf 'Hall identification module did not unload cleanly\n'
            status=1
        fi
        exit "$status"
    }
    trap cleanup EXIT
    trap 'exit 1' HUP INT TERM

    for module in salami_hall_identify ist8801_hall mxm1120_slider; do
        if [ -d "/sys/module/$module" ]; then
            printf 'Hall module %s already loaded\n' "$module"
            exit 1
        fi
    done
    insmod "$modules_dir/salami-hall-identify.ko" || exit 1
    identify_loaded=1
    for attempt in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
        [ ! -r "$selector/pair" ] || break
        sleep 1
    done
    dmesg | grep -F 'salami-hall-identify hall-identify:' || :
    if [ ! -r "$selector/pair" ]; then
        printf 'Hall driver selection skipped without an identified pair\n'
        exit 1
    fi
    pair=$(cat "$selector/pair") || exit 1
    case "$pair" in
        IST8801) driver=ist8801-hall; module=ist8801_hall; down=0018; up=0019 ;;
        MXM1120) driver=mxm1120-slider; module=mxm1120_slider; down=000c; up=000d ;;
        *) printf 'Unexpected Hall pair %s\n' "$pair"; exit 1 ;;
    esac
    printf 'Hall selected %s (%s)\n' "$pair" "$driver"

    rmmod salami_hall_identify || exit 1
    identify_loaded=0
    insmod "$modules_dir/$driver.ko" || exit 1
    slider_module=$module
    loaded_driver=$driver

    for attempt in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
        for child in "/sys/bus/i2c/drivers/$driver"/*-"$down"; do
            [ -L "$child" ] || continue
            down_client=${child##*/}
            up_client=${down_client%-*}-$up
            [ -L "/sys/bus/i2c/drivers/$driver/$up_client" ] || continue
            for node in /sys/class/input/event*; do
                [ -r "$node/device/name" ] || continue
                [ "$(cat "$node/device/name")" = 'Alert slider' ] || continue
                path=$(readlink -f "$node") || continue
                case "$path" in
                    */"$down_client"/*|*/"$up_client"/*)
                        device=/dev/input/${node##*/}
                        [ -c "$device" ] || continue
                        if [ -n "$driver_state" ]; then
                            printf '%s\n' "$slider_module" > "$driver_state" || exit 1
                            slider_module=
                            printf 'Hall slider ready at %s\n' "$device"
                            exit 0
                        fi
                        printf 'Hall observing %s for %s seconds\n' "$device" "$observe_seconds"
                        timeout -k 1 "$((observe_seconds + 4))" "$modules_dir/read-hall-slider" "$device" "$observe_seconds"
                        exit $?
                        ;;
                esac
            done
        done
        sleep 1
    done
    printf 'Hall selected driver did not register a slider from both clients\n'
    exit 1
)
