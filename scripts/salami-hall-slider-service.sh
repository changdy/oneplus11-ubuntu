#!/bin/sh
set -eu

modules_dir=/usr/lib/salami/hall-slider
driver_state=/run/salami-hall-slider/driver

case "${1:-}" in
    start)
        actual_release=$(uname -r)
        expected_release=$(cat "$modules_dir/kernel-release")
        if [ "$actual_release" != "$expected_release" ]; then
            printf 'Hall modules are for kernel %s, running %s\n' "$expected_release" "$actual_release" >&2
            exit 1
        fi
        . "$modules_dir/hall-slider-probe.sh"
        hall_slider_session "$modules_dir" 0 "$driver_state"
        ;;
    stop)
        [ -f "$driver_state" ] || exit 0
        module=$(cat "$driver_state")
        case "$module" in
            ist8801_hall|mxm1120_slider) ;;
            *) printf 'Invalid Hall driver state\n' >&2; exit 1 ;;
        esac
        if [ -d "/sys/module/$module" ]; then
            rmmod "$module"
        fi
        rm -f "$driver_state"
        ;;
    *) printf 'Usage: %s start|stop\n' "$0" >&2; exit 2 ;;
esac
