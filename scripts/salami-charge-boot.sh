#!/bin/bash
# UPower 1.91 caches CHARGE_LIMIT on first detection. If that detection
# raced udev, let UPower read its own saved choice again, once per boot.
set -euo pipefail
bat=/sys/class/power_supply/qcom-battmgr-bat
state=/var/lib/upower/charging-threshold-status
dev=/org/freedesktop/UPower/devices/battery_qcom_battmgr_bat
bus=org.freedesktop.UPower

ready() {
    [[ -e $bat/charge_control_start_threshold && -e $bat/charge_control_end_threshold ]] &&
        [[ $(udevadm info -q property --property=CHARGE_LIMIT --value "$bat") == 75,80 ]] &&
        [[ $(cat "$bat/present" 2>/dev/null) == 1 ]] &&
        cat "$bat"/charge_control_{start,end}_threshold >/dev/null 2>&1
}

restored() {
    local props
    props=$(busctl --timeout=5 get-property "$bus" "$dev" "$bus.Device" \
        ChargeThresholdSupported ChargeStartThreshold ChargeEndThreshold ChargeThresholdEnabled) || return 1
    case $(<"$state") in
        1) [[ $props == $'b true\nu 75\nu 80\nb true' &&
              $(<"$bat/charge_control_start_threshold") == 75 &&
              $(<"$bat/charge_control_end_threshold") == 80 ]] ;;
        0) [[ $props == $'b true\nu 75\nu 80\nb false' ]] ;;
    esac
}

for attempt in {1..30}; do
    if ready; then
        [[ -f $state && $(stat -c %s "$state") == 1 && $(<"$state") =~ ^[01]$ ]] || exit 0
        if ! restored; then
            echo 'Battery limits were not restored. Rechecking with UPower.'
            systemctl try-restart upower.service
            restored || { echo 'UPower charge limit verification failed' >&2; exit 1; }
        fi
        echo 'UPower charge limit matches the saved selection.'
        exit 0
    fi
    sleep 1
done
echo 'Salami battery or udev charge limit unavailable, leaving UPower unchanged.'
