#!/usr/bin/bash
set -Eeuo pipefail
exec >/dev/console 2>&1
trap 'printf "Screenshot fixture command failed at line %s: %s\n" "$LINENO" "$BASH_COMMAND"' ERR

finish() {
    status=$?
    trap - EXIT
    if (( status != 0 )); then
        echo "SALAMI_SCREENSHOT_KEYS_FAIL status=$status"
        ls -l /dev/uinput /dev/input || :
        dmesg | tail -30 || :
        for node in /sys/class/input/event*; do
            test -e "$node" || continue
            cat "$node/device/name" "$node/device/phys" || :
            udevadm test "$(realpath "$node")" 2>&1 | grep -E 'screenshot|salami-volume|salami-power' || :
        done
        journalctl -b --no-pager -u salami-screenshot-keys.service -u salami-screenshot-session -n 100 || :
        tail -100 /run/salami-screenshot-fixture/phosh.log 2>/dev/null || :
    fi
    systemctl --no-block poweroff
}
trap finish EXIT

if [[ -f /fixture/uinput.ko ]]; then insmod /fixture/uinput.ko; fi
echo 'uinput ready'
insmod /fixture/salami_chord_fixture.ko
echo 'Loaded simulated hardware buttons'
udevadm wait --timeout=90 /dev/input/salami-power /dev/input/salami-volume-down
udevadm settle --timeout=90
for attempt in {1..60}; do
    if systemctl is-active --quiet salami-screenshot-keys.service; then break; fi
    sleep 0.5
done
systemctl is-active salami-screenshot-keys.service
for dev in /dev/input/salami-power /dev/input/salami-volume-down; do
    udevadm info --query=property "$dev" | grep -E '^DEVLINKS=|^SYSTEMD_WANTS='
done

install -d -o salami -g salami /run/salami-screenshot-fixture
systemd-run --unit=salami-screenshot-session --collect --uid=salami \
    -p PAMName=login -p TTYPath=/dev/tty1 -p StandardInput=tty \
    -p StandardOutput=journal+console -p StandardError=journal+console \
    /fixture/session.sh
for attempt in {1..150}; do
    if test -e /run/salami-screenshot-fixture/ready; then break; fi
    if test -e /run/salami-screenshot-fixture/session-failed; then break; fi
    sleep 0.5
done
test -e /run/salami-screenshot-fixture/ready
echo 'Phosh seat ready for hardware input'

python3 /fixture/check-events.py
printf '%s\n' SALAMI_SCREENSHOT_KEYS_PASS
