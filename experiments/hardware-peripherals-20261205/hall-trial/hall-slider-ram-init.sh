#!/bin/sh
set -eu

stage=boot
finish() {
    result=$?
    trap - EXIT
    if [ "$result" -eq 0 ]; then
        echo SALAMI_HALL_SLIDER_QEMU_PASS
    else
        echo "SALAMI_HALL_SLIDER_QEMU_FAIL stage=$stage status=$result"
        for path in /run/hall-fixture.txt /run/hall-pair.txt; do [ ! -e "$path" ] || cat "$path"; done
        dmesg | tail -n 35
    fi
    poweroff -f
    sleep 20
}
trap finish EXIT
. /hall/hall-slider-probe.sh

rail_counts() {
    for node in /sys/class/regulator/regulator.*; do
        name=$(cat "$node/name")
        case "$name" in
            qemu-hall-vdd|qemu-hall-vio) printf '%s=%s\n' "$name" "$(cat "$node/num_users")" ;;
        esac
    done
}

wait_line() {
    expected=$1
    for attempt in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
        grep -Fxq "$expected" "$log" && return 0
        kill -0 "$probe" 2>/dev/null || return 1
        sleep 0.2
    done
    return 1
}

wait_event() {
    index=$1
    expected="Hall event ABS_SND_PROFILE=$2"
    for attempt in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
        event=$(grep '^Hall event ABS_SND_PROFILE=' "$log" | sed -n "${index}p")
        if [ -n "$event" ]; then
            if [ "$event" = "$expected" ]; then return 0; fi
            printf 'Hall event %s expected %s, got %s\n' "$index" "$expected" "$event"
            return 1
        fi
        kill -0 "$probe" 2>/dev/null || return 1
        sleep 0.2
    done
    return 1
}

log=/run/hall-fixture.txt
position=/sys/module/salami_hall_fixture/parameters/position
baseline=$(rail_counts)
test -n "$baseline"

check_loaded_pair() {
    pair=$1
    chosen=$2
    alternate=$3
    param=$4
    insmod /fixture/salami_hall_fixture.ko "$param"
    hall_probe_slider 12 "$log" &
    probe=$!
    wait_line 'Hall initial ABS_SND_PROFILE=1'
    test -d "/sys/module/$chosen"
    test ! -d "/sys/module/$alternate"
    test ! -d /sys/module/salami_hall_identify
    event_index=0
    # Bottom, top, center; then positive and negative 31/30-count boundaries.
    while read -r sample expected; do
        event_index=$((event_index + 1))
        printf '%s\n' "$sample" > "$position"
        wait_event "$event_index" "$expected"
    done <<'SAMPLES'
2 2
0 0
1 1
4 0
3 1
6 2
5 1
SAMPLES
    wait "$probe"
    cat "$log"
    grep -Fq "Hall selected $pair " "$log"
    grep -Fxq 'Hall observed position mask=0x7' "$log"
    test "$(grep -c '^Hall event ABS_SND_PROFILE=' "$log")" -eq "$event_index"
    printf 'Hall %s physical detents and 30/31-count boundaries verified\n' "$pair"
    grep -Fxq 'Hall slider driver unloaded' "$log"
    test ! -d "/sys/module/$chosen"
    test "$(rail_counts)" = "$baseline"
    echo "Hall $pair recovered both rails after sampling"
    rmmod salami_hall_fixture
}

stage=ist8801
check_loaded_pair IST8801 ist8801_hall mxm1120_slider mxm1120=0
stage=mxm1120
check_loaded_pair MXM1120 mxm1120_slider ist8801_hall mxm1120=1
stage=incomplete-pair
insmod /fixture/salami_hall_fixture.ko mxm1120=1 only_upper=1
if hall_probe_slider 1 /run/hall-pair.txt; then
    exit 1
fi
cat /run/hall-pair.txt
grep -Fxq 'Hall driver selection skipped without an identified pair' /run/hall-pair.txt
test ! -d /sys/module/ist8801_hall
test ! -d /sys/module/mxm1120_slider
test ! -d /sys/module/salami_hall_identify
test "$(rail_counts)" = "$baseline"
rmmod salami_hall_fixture
