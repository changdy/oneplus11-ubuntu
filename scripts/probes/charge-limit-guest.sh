#!/usr/bin/env bash
set -Eeuo pipefail
export LC_ALL=C
cd /usr/local/libexec/salami-check
bat=/sys/class/power_supply/qcom-battmgr-bat
state=/var/lib/upower/charging-threshold-status
rule=/usr/lib/udev/rules.d/80-salami-charge-limit.rules
trap 'echo "CHARGE_FAIL line=$LINENO"; cat /proc/device-tree/compatible | tr "\000" " "; echo; journalctl -b -u upower.service -u systemd-udevd.service --no-pager | tail -20; test ! -e "$bat" || udevadm info --query=property --path="$bat" | grep -E "LIMIT|THRESHOLD"; dmesg | grep -e simulated -e "power_supply" | tail' ERR
trap 'systemctl --no-block poweroff' EXIT
systemctl start systemd-udevd.service polkit.service
udevadm verify ./80-salami-charge-limit.rules
if [[ -f test-charge-tile.py && ( ! -e first-boot-done || -e check-disabled ) ]]; then
    # Reproduce UPower seeing the battery before the udev property is ready.
    mv "$rule" ./delayed-rule
    udevadm control --reload
fi
insmod ./simulated_battery.ko
udevadm settle --timeout=12
test -e "$bat/charge_control_end_threshold"
systemctl start upower.service
bus=org.freedesktop.UPower
iface=$bus.Device
for attempt in {1..12};do
    dev=$(upower -e | grep -m1 /battery_ || :)
    if test -n "$dev"; then break; fi
    sleep .3
done
echo "CHARGE_DEVICE $dev"
test -n "$dev"
prop() { busctl get-property "$bus" "$dev" "$iface" "$1"; }
enable() { busctl call "$bus" "$dev" "$iface" EnableChargeThreshold b "$1"; }
if [[ -f test-charge-tile.py ]]; then
    service=salami-charge-limit.service
    systemctl is-enabled --quiet "$service"
    old=$(systemctl show -p MainPID --value upower.service)
    if [[ -e delayed-rule ]]; then
        test "$(prop ChargeThresholdSupported)" = 'b false'
        mv ./delayed-rule "$rule"
        udevadm control --reload
        udevadm trigger --action=change --settle "$bat"
        test "$(prop ChargeThresholdSupported)" = 'b false'
        echo "CHARGE_STALE saved=$(cat "$state") end=$(cat "$bat/charge_control_end_threshold")"
        systemctl start --wait "$service"
        test "$old" != "$(systemctl show -p MainPID --value upower.service)"
        test "$(prop ChargeThresholdSupported)" = 'b true'
        echo "CHARGE_RECOVERED saved=$(cat "$state")"
    else
        systemctl start --wait "$service"
        test "$old" = "$(systemctl show -p MainPID --value upower.service)"
        echo CHARGE_NO_RESTART_PASS
    fi
fi
recheck() {
    echo "CHARGE_READ start=$(cat "$bat/charge_control_start_threshold") end=$(cat "$bat/charge_control_end_threshold") enabled=$(prop ChargeThresholdEnabled)"
    test "$(prop ChargeThresholdSupported)" = 'b true'
    test "$(prop ChargeThresholdEnabled)" = 'b true'
    test "$(prop ChargeStartThreshold)" = 'u 75'
    test "$(prop ChargeEndThreshold)" = 'u 80'
    test "$(cat "$bat/charge_control_start_threshold")" = 75
    test "$(cat "$bat/charge_control_end_threshold")" = 80
    printf '1' | cmp - "$state"
}
point() {
    echo "$1" >/sys/module/simulated_battery/parameters/soc
    local status=$(cat "$bat/status")
    echo "CHARGE_POINT $1 $status"
    test "$status" = "$2"
}
if [[ -e check-disabled ]]; then
    test "$(prop ChargeThresholdEnabled)" = 'b false'
    printf '0' | cmp - "$state"
    point 85 Charging
    enable true
    recheck
    echo CHARGE_DISABLED_PASS
elif [[ ! -e first-boot-done ]]; then
    if [[ -e $rule ]]; then
        cmp ./80-salami-charge-limit.rules "$rule"
        recheck
    else
        test "$(prop ChargeThresholdSupported)" = 'b false'
        install -Dm644 ./80-salami-charge-limit.rules "$rule"
        udevadm control --reload
        udevadm trigger --action=change --settle "$bat"
        udevadm info -q property -p "$bat" | grep -Fx 'CHARGE_LIMIT=75,80'
        systemctl restart upower.service
        test "$(prop ChargeThresholdSupported)" = 'b true'
        enable true
    fi
    recheck
    point 85 'Not charging'
    point 76 'Not charging'
    point 75 Charging
    point 79 Charging
    point 80 'Not charging'
    point 81 'Not charging'
    point 77 'Not charging'
    point 75 Charging
    point 80 'Not charging'
    touch first-boot-done
    echo CHARGE_ENABLE_PASS
else
    recheck
    point 85 'Not charging'
    echo CHARGE_BOOT_PASS
    enable false
    point 85 Charging
    udevadm trigger --action=change --settle "$bat"
    systemctl restart upower.service
    test "$(prop ChargeThresholdEnabled)" = 'b false'
    test "$(cat "$bat/charge_control_end_threshold")" = 100
    printf '0' | cmp - "$state"
    echo CHARGE_DISABLE_PASS
    enable true
    recheck
    point 85 'Not charging'
    if [[ -f test-charge-tile.py ]]; then
        export XDG_RUNTIME_DIR GDK_BACKEND=wayland WAYLAND_DISPLAY=charge-test
        XDG_RUNTIME_DIR=$(mktemp -d)
        export WLR_BACKENDS=headless WLR_HEADLESS_OUTPUTS=1 WLR_RENDERER=pixman
        export XDG_CURRENT_DESKTOP=Phosh:GNOME GSETTINGS_BACKEND=memory NO_AT_BRIDGE=1 GIO_USE_VFS=local
        export LC_ALL=C.UTF-8 G_DEBUG=fatal-criticals
        dbus-run-session -- bash -ec '
            phoc -S --no-xwayland --socket "$WAYLAND_DISPLAY" &
            pid=$!
            trap "kill $pid || :" EXIT
            for i in {1..100}; do
                [[ ! -S $XDG_RUNTIME_DIR/$WAYLAND_DISPLAY ]] || break
                sleep .2
            done
            python3 -u test-charge-tile.py
        '
        test "$(prop ChargeThresholdEnabled)" = 'b false'
        printf '0' | cmp - "$state"
        point 85 Charging
        touch check-disabled
    fi
    echo CHARGE_RESTORE_PASS
fi
