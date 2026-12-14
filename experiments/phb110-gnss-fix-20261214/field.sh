#!/bin/bash
set -Eeuo pipefail
export LC_ALL=C DEBIAN_FRONTEND=noninteractive
cd /run/salami-gnss-verify
umask 077
mm=ModemManager.service
drop=/run/systemd/system/ModemManager.service.d/91-salami-gnss-test.conf
base=3064a0ca6815308e25034c4e1a62afc536f333039d302c291bd0ec96ecd6a977
new=2d5184a423b7268f55adef177a4e296fb3b4b53021eb381ce9dc874b3ddce79a
pid() { systemctl show "$mm" -p MainPID --value; }
hash() { sha256sum "$1" | cut -d' ' -f1; }
modem() { mmcli -L -J | python3 -IB -c 'import sys,json; m,=json.load(sys.stdin)["modem-list"];print(m)'; }
prop() { busctl --system get-property org.freedesktop.ModemManager1 "$(modem)" "org.freedesktop.ModemManager1.Modem.$1" "$2"; }
empty_calls() { [[ "$(prop Voice Calls)" == 'ao 0' ]]; }
connected() { mmcli -m any -K | grep -E '^modem.generic.state *: connected$' >/dev/null; }
ims() {
    local report
    report=$(/usr/lib/salami/check-ims --settings) || return 1
    grep -qx 'registration: registered' <<<"$report" && grep -qx 'voice service: available' <<<"$report"
}
idle() {
    empty_calls && connected && ims && [[ "$(prop Location Enabled)" = 'u 9' ]] &&
        [[ "$(prop Location SignalsLocation)" = 'b false' ]] &&
        [[ "$(qmicli -d qrtr://0 --loc-get-engine-lock)" = *"lock: all" ]] &&
        [[ -z "$(dpkg --audit)" ]] && ! pgrep -x 'apt|apt-get|dpkg' >/dev/null
}
ready() {
    for i in $(seq 1 75); do
        if systemctl is-active --quiet "$mm" && connected 2>/dev/null && systemctl is-active --quiet 81voltd && ims 2>/dev/null; then
            date --iso-8601=seconds
            echo "connected IMS registered voice available pid=$(pid)"
            return 0
        fi
        sleep 2
    done
    return 1
}
verify() {
    local active
    active=$(pid)
    test "$(hash /proc/$active/exe)" = "$new"
    test "$(prop Location Capabilities)" = 'u 15'
    idle
    python3 -IBu verify.py --seconds "$1"
    idle
    test "$(pid)" = "$active"
    test "$(systemctl show "$mm" -p NRestarts --value)" = 0
    systemctl show "$mm" 81voltd -p Id -p ActiveState -p MainPID -p NRestarts
    date --iso-8601=seconds
}
test "$(head -c8 /proc/sys/kernel/random/boot_id)" = b652b3cb
test "$(hash /usr/sbin/ModemManager)" = "$base"
test "$(hash /usr/lib/firmware/qcom/sm8550/oneplus/salami/modem.mdt)" = c5ca97e5506a5d15ee915b4e62abaee0af461371e5064c04f5e47cb5a7ff518c
test "$(tr -d '\0' </proc/device-tree/model)" = 'OnePlus 11 (salami)'
test "$(cat /etc/salami-userdata-build)" = phb110-ubuntu-userdata-20261205T050700Z
test "$(hash ram/usr/sbin/ModemManager)" = "$new"
test "$(hash ram/usr/lib/salami/gnss)" = ece3495394ba2d9f58929c9f250228a1165b79c65140f04d09edbc121bd94015
test "$(hash before.deb)" = c92b4974dcad462da9f6f020565da70ac608bfb70ed536458f0f4306f5025a39
test "$(hash after.deb)" = 317dbce08b94b66c8b837a9356b20c1d150ea90e8ce65fb31a319e01cdb8af8e
test ! -e "$drop"
test ! -e /usr/lib/salami/gnss
idle
before=$(cat /sys/class/net/qmapmux0.0/statistics/tx_bytes)
sleep 3
idle
test $(( $(cat /sys/class/net/qmapmux0.0/statistics/tx_bytes) - before )) -lt 8192
date --iso-8601=seconds
echo "PHB110 idle, source and package hashes verified, IMS ready"
rollback() {
    trap - ERR
    set +e
    echo "FAIL $1 line $2"
    rm -f -- "$drop"
    systemctl daemon-reload
    if modem >/dev/null 2>&1 && ! empty_calls; then
        echo 'Rollback restart deferred while a call may be active'
        exit 1
    fi
    if [[ $1 = install ]]; then dpkg -i ./before.deb; else systemctl restart "$mm"; fi
    ready && test "$(hash /proc/$(pid)/exe)" = "$base" && echo ROLLED_BACK
    exit 1
}
if [[ $1 = trial ]]; then
    test "$(hash /proc/$(pid)/exe)" = "$base"
    mkdir -p "$(dirname "$drop")"
    trap 'rollback trial "$LINENO"' ERR
    cat > "$drop" <<'UNIT'
[Service]
BindReadOnlyPaths=/run/salami-gnss-verify/ram/usr/sbin/ModemManager:/usr/sbin/ModemManager
BindReadOnlyPaths=/run/salami-gnss-verify/ram/usr/lib/salami:/usr/lib/salami
UNIT
    systemctl daemon-reload
    empty_calls
    systemctl restart "$mm"
    ready
    verify 14
    rm -- "$drop"
    systemctl daemon-reload
    test "$(hash /usr/sbin/ModemManager)" = "$base"
    echo 'RAM_TRIAL_PASS'
elif [[ $1 = install ]]; then
    test "$(hash /proc/$(pid)/exe)" = "$new"
    grep -qx RAM_TRIAL_PASS trial.log
    trap 'rollback install "$LINENO"' ERR
    empty_calls
    dpkg -i ./after.deb
    ready
    test "$(hash /usr/sbin/ModemManager)" = "$new"
    test "$(hash /usr/lib/salami/gnss)" = "$(hash ram/usr/lib/salami/gnss)"
    test "$(dpkg-query -W -f='${Version}' modemmanager)" = 1.25.95-1ubuntu1+salami2
    verify 20
    verify 9
    echo 'INSTALLED_PASS'
fi
