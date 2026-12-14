#!/bin/sh
set -eu
stage=load

finish() {
    status=$?
    trap - EXIT
    if [ "$status" -eq 0 ]; then
        echo SALAMI_TORCH_PMIC_QEMU_PASS
    else
        echo "SALAMI_TORCH_PMIC_QEMU_FAIL stage=$stage status=$status"
        dmesg | tail -n 16
    fi
    poweroff -f
    sleep 10
}
trap finish EXIT

insmod /fixture/led-class-flash.ko
insmod /fixture/salami-torch-pmic.ko
insmod /fixture/leds-qcom-flash.ko
params=/sys/module/salami_torch_pmic/parameters
led=/sys/class/leds/white:flash
test -d "$led"
test "$(cat "$led/brightness")" = 0
test -z "$(cat "$led/flash_fault")"

wait_state() {
    for attempt in $(seq 1 40); do
        actual=$(cat "$params/state")
        case "$actual" in
            $1) printf '%s %s\n' "$stage" "$actual"; return 0 ;;
        esac
        sleep 0.05
    done
    printf '%s expected "%s", observed "%s"\n' "$stage" "$1" "$actual"
    return 1
}

stage=low-torch
printf '1\n' > "$led/brightness"
wait_state 'module=80 channels=03 resolution=03 target=00/00 timer=00/00 rejected=0'
test "$(cat "$led/brightness")" = 1
test -z "$(cat "$led/flash_fault")"

stage=fault-readback
printf 'Y\n' > "$params/over_temperature"
fault=$(cat "$led/flash_fault")
printf 'Injected flash fault: %s\n' "$fault"
case "$fault" in *over-temperature*) ;; *) exit 1 ;; esac
printf 'N\n' > "$params/over_temperature"
test -z "$(cat "$led/flash_fault")"

stage=low-torch-off
printf '0\n' > "$led/brightness"
wait_state 'module=00 channels=00 resolution=03 target=00/00 timer=00/00 rejected=0'

stage=rejected-enable
printf 'Y\n' > "$params/fail_channels"
printf '1\n' > "$led/brightness"
wait_state 'module=00 channels=00 resolution=03 target=00/00 timer=00/00 rejected=1'

stage=recovery
printf 'N\n' > "$params/fail_channels"
printf '0\n' > "$led/brightness"
max=$(cat "$led/max_brightness")
test "$max" = 255
printf '%s\n' "$max" > "$led/brightness"
wait_state 'module=80 channels=03 resolution=03 target=31/31 timer=00/00 rejected=1'

stage=recovery-off
printf '0\n' > "$led/brightness"
wait_state 'module=00 channels=00 resolution=03 target=00/00 timer=00/00 rejected=1'
test -z "$(cat "$led/flash_fault")"
rmmod leds_qcom_flash
test ! -e "$led"
rmmod salami_torch_pmic
rmmod led_class_flash
