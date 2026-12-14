#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname -- "$0")"
exec >field.log 2>&1
export LC_ALL=C DEBIAN_FRONTEND=noninteractive
unit=ModemManager.service
stock=modemmanager_1.25.95-1ubuntu1_arm64.deb
fixed=modemmanager_1.25.95-1ubuntu1+salami1_arm64.deb
original=ce1c22f8225d22c1305d02aea93e157c212dcc8b91c03aad59d7e0b22739625b
patched=3064a0ca6815308e25034c4e1a62afc536f333039d302c291bd0ec96ecd6a977
msg() { date +'%FT%T%z'; echo "$*"; }
main_pid() { systemctl show "$unit" -p MainPID --value; }
digest() { sha256sum "$1" | cut -d' ' -f1; }
active() { nmcli -t -f UUID,TYPE connection show --active | awk -F: '$2=="gsm" {print $1}'; }
nocall() {
    local modem
    modem=$(mmcli -L -J | python3 -B -c 'import json,sys; x,=json.load(sys.stdin)["modem-list"];print(x)') || return 1
    test "$(busctl --system get-property org.freedesktop.ModemManager1 "$modem" org.freedesktop.ModemManager1.Modem.Voice Calls)" = 'ao 0'
}
restore_profile() {
    local i
    for i in {1..55}; do
        if [[ "$(active)" == "$profile" && -e /sys/class/net/qmapmux0.0/ifindex ]] && ip -o -4 addr show dev qmapmux0.0 scope global | grep -q inet; then return 0; fi
        if [[ $i == 16 || $i == 37 ]] && nmcli -t -f TYPE,STATE dev status | grep -qx gsm:disconnected; then
            nmcli --wait 40 connection up uuid "$profile" >/dev/null || :
        fi
        sleep 1
    done
    return 1
}
stable() {
    systemctl is-active --quiet "$unit"
    test "$(main_pid)" = "$pid"
    test "$(systemctl show "$unit" -p NRestarts --value)" = 0
    test "$(digest /proc/"$pid"/exe)" = "$patched"
    test "$(digest /usr/sbin/ModemManager)" = "$patched"
}
transport() {
    local n
    stable
    test "$(active)" = "$profile"
    n=$(cat /sys/class/net/qmapmux0.0/ifindex)
    msg "Checking $1 ifindex=$n PID=$pid restarts=0"
    if timeout 47 python3 -B verify-cellular.py; then
        echo "bound HTTPS passed"
    else
        echo "HTTPS did not pass, checking original carrier redirect"
        timeout 26 python3 -B portal.py
    fi
    test "$(cat /sys/class/net/qmapmux0.0/ifindex)" = "$n"
    stable
}
rollback() {
    local rc=$?
    trap - EXIT
    if ((rc!=0)); then
        set +e
        msg "FAIL status=$rc, attempting stock restoration"
        if [[ "$(digest /usr/sbin/ModemManager)" != "$original" || "$(dpkg-query -W -f='${Version}' modemmanager)" != 1.25.95-1ubuntu1 ]]; then
            dpkg -i "./$stock"
        fi
        if [[ "$(digest "/proc/$(main_pid)/exe")" != "$original" ]]; then
            systemctl restart "$unit"
        fi
        if restore_profile && [[ "$(digest "/proc/$(main_pid)/exe")" == "$original" ]]; then msg "ROLLED BACK stock and GSM"; else msg "CHECK RESTORATION"; fi
    fi
    exit "$rc"
}
msg "START package and connectivity validation"
test "$(cat /proc/sys/kernel/random/boot_id)" = "$1"
test "$(findmnt -n -o FSTYPE -T "$PWD")" = tmpfs
sha256sum -c --strict SHA256SUMS
test "$(dpkg-query -W -f='${Version}' modemmanager)" = 1.25.95-1ubuntu1
test "$(digest /usr/sbin/ModemManager)" = "$original"
test "$(digest "/proc/$(main_pid)/exe")" = "$original"
test -z "$(dpkg --audit)"
test "$(systemctl is-active 81voltd || :)" = inactive
profile=$(active)
[[ "$profile" =~ ^[a-f0-9-]{36}$ ]]
nocall
test -e /sys/class/net/qmapmux0.0/ifindex
msg 'Installing only ModemManager'
trap rollback EXIT
trap 'exit 1' INT TERM HUP
dpkg -i "./$fixed"
test "$(dpkg-query -W -f='${Version}' modemmanager)" = 1.25.95-1ubuntu1+salami1
pid=$(main_pid)
stable
restore_profile
transport 'after upgrade'
for i in 1 2 3; do
    stable
    nocall
    previous=$(cat /sys/class/net/qmapmux0.0/ifindex)
    t=$SECONDS
    msg "ROUND $i disconnect ifindex=$previous"
    nmcli --wait 30 connection down uuid "$profile" >/dev/null
    for j in {1..30}; do
        [[ ! -e /sys/class/net/qmapmux0.0/ifindex ]] && break
        sleep .3
    done
    test ! -e /sys/class/net/qmapmux0.0/ifindex
    stable
    if [[ -z "$(active)" ]]; then nmcli --wait 75 connection up uuid "$profile" >/dev/null || :; fi
    restore_profile
    current=$(cat /sys/class/net/qmapmux0.0/ifindex)
    test "$current" != "$previous"
    msg "ROUND $i restored after $((SECONDS-t))s ifindex=$current"
    transport "round $i"
    msg "ROUND $i OK"
done
test -z "$(dpkg --audit)"
stable
test "$(active)" = "$profile"
msg "COMPLETE PID=$pid restarts=0"
trap - EXIT
