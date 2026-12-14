#!/bin/sh
# Orderly Bootloader entry from the installed PHB110 via its tty1 console.
set -eu
case $#:${1:-} in
    0:|1:--logout-idle) ;;
    *) echo 'Usage: enter-salami-fastboot.sh [--logout-idle]' >&2; exit 2 ;;
esac

test "$(id -u)" = 0
test "$(tr -d '\000' </sys/firmware/devicetree/base/model)" = 'OnePlus 11 (salami)'
test "$(uname -r)" = 7.3.5-salami-phosh-adsp-rpmh-trial
test "$(cat /etc/salami-userdata-build)" = phb110-ubuntu-userdata-20261205T050700Z
test "$(findmnt -rn -o SOURCE,FSTYPE /)" = '/dev/sda14 ext4'
test ! -e /run/salami-voice-ram/boot-id
modem=$(mmcli -L -J | python3 -c 'import json,sys; modem, = json.load(sys.stdin)["modem-list"]; print(modem)')
test "$(busctl --system get-property org.freedesktop.ModemManager1 "$modem" org.freedesktop.ModemManager1.Modem.Voice Calls)" = 'ao 0'
test "$(head -1 /proc/asound/card0/pcm2c/sub0/status)" = closed
test "$(cat /sys/class/tty/tty0/active)" = tty7
systemctl is-active --quiet getty@tty1.service
session=$(loginctl show-seat seat0 -p ActiveSession --value)
if [ "${1:-}" = --logout-idle ] && [ "$(loginctl show-session "$session" -p Class --value)" = user ]; then
    test "$(loginctl show-session "$session" -p Name --value)" = salami
    test "$(loginctl show-session "$session" -p LockedHint --value)" = yes
    test "$(loginctl show-session "$session" -p IdleHint --value)" = yes
    uid=$(id -u salami)
    as_owner() {
        runuser -u salami -- env XDG_RUNTIME_DIR="/run/user/$uid" \
            DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" "$@"
    }
    test "$(as_owner busctl --user --timeout=4s call org.gnome.SessionManager /org/gnome/SessionManager \
        org.gnome.SessionManager IsInhibited u 1)" = 'b false'
    test "$(loginctl show-seat seat0 -p ActiveSession --value)" = "$session"
    as_owner timeout 8 gnome-session-quit --logout --no-prompt
    i=0
    while :; do
        session=$(loginctl show-seat seat0 -p ActiveSession --value)
        if [ -n "$session" ] && [ "$(loginctl show-session "$session" -p Class --value 2>/dev/null || :)" = greeter ]; then break; fi
        test "$i" -lt 50 || { echo 'Waiting for the desktop to finish normal logout' >&2; exit 18; }
        sleep .5
        i=$((i+1))
    done
    echo 'Locked, idle desktop logged out through its session manager'
fi
test "$(loginctl show-session "$session" -p Class --value)" = greeter
test "$(cat /sys/class/tty/tty0/active)" = tty7

switch_vt() {
    timeout 6 busctl --system call org.freedesktop.login1 /org/freedesktop/login1/seat/seat0 \
        org.freedesktop.login1.Seat SwitchTo u "$1"
}
stopped=''
restore() {
    for unit in $stopped; do timeout 5 systemctl --no-block start "$unit" || :; done
    switch_vt 7 || :
}
trap restore EXIT
switch_vt 1
i=0
while test "$(cat /sys/class/tty/tty0/active)" != tty1; do
    test "$i" -lt 10 || exit 16
    sleep .4
    i=$((i+1))
done
echo 'Greeter released tty7; tty1 is active'
for unit in greetd.service 81voltd.service ModemManager.service; do
    if ! systemctl is-active --quiet "$unit"; then continue; fi
    stopped="$unit $stopped"
    timeout 5 systemctl --no-block --no-ask-password stop "$unit"
    i=0
    while test "$(timeout 3 systemctl show "$unit" -p ActiveState --value)" != inactive; do
        test "$i" -lt 14 || exit 17
        sleep .45
        i=$((i+1))
    done
    printf '%s inactive\n' "$unit"
done
timeout 18 sync
echo 'Filesystem sync completed'
manager=org.freedesktop.login1
path=/org/freedesktop/login1
iface=org.freedesktop.login1.Manager
parameter() { timeout 5 busctl --system get-property "$manager" "$path" "$iface" RebootParameter; }
test "$(parameter)" = 's ""'
timeout 5 busctl --system call "$manager" "$path" "$iface" SetRebootParameter s bootloader
readback=$(parameter) || readback=
printf 'Reboot parameter on logind: %s\n' "$readback"
if [ "$readback" != 's "bootloader"' ]; then
    timeout 5 busctl --system call "$manager" "$path" "$iface" SetRebootParameter s '' || :
    exit 19
fi
if ! timeout 7 systemctl --no-block --no-ask-password --reboot-argument=bootloader reboot; then
    timeout 5 busctl --system call "$manager" "$path" "$iface" SetRebootParameter s '' || :
    exit 20
fi
trap - EXIT
echo 'Orderly Bootloader reboot acknowledged'
