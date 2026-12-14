#!/bin/bash
set -Eeuo pipefail
export LC_ALL=C DEBIAN_FRONTEND=noninteractive
cd /run/salami-gnss-verify
umask 077
mm=ModemManager.service
drop=/run/systemd/system/ModemManager.service.d/91-salami-gnss-test.conf
base=2d5184a423b7268f55adef177a4e296fb3b4b53021eb381ce9dc874b3ddce79a
new=116d561b0514acdfbe756aead01f67fd48176d393da470cc85e9c6f742de3677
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
    python3 -IBu verify3.py --seconds "$1"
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
test "$(hash ram3/usr/sbin/ModemManager)" = "$new"
test "$(hash ram3/usr/lib/salami/gnss)" = ecf604fd091e6fd6ceb4eec33958c5884dc10920a774547a16f65b2d08a217c7
test "$(hash after.deb)" = 317dbce08b94b66c8b837a9356b20c1d150ea90e8ce65fb31a319e01cdb8af8e
test "$(hash three.deb)" = 1c732c0e41dee3bacf7472597982d941d1ec6d5b87659e82d457f2888c0a6eca
test ! -e "$drop"
test -x /usr/lib/salami/gnss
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
    if modem >/dev/null 2>&1 && ! empty_calls; then
        echo 'Rollback restart deferred while a call may be active'
        exit 1
    fi
    if [[ $1 = install ]]; then dpkg -i ./after.deb; else systemctl restart "$mm"; fi
    ready && test "$(hash /proc/$(pid)/exe)" = "$base" && echo ROLLED_BACK
    exit 1
}
test "$(hash /proc/$(pid)/exe)" = "$base"
test "$(hash verify3.py)" = 2817f6dea7fb267104f01e03b66a2609c10d156393d555d43269923bf1ffe4f1
test "$(prop Location Capabilities)" = 'u 15'
trap 'rollback install "$LINENO"' ERR
empty_calls
dpkg -i ./three.deb
ready
test "$(hash /usr/sbin/ModemManager)" = "$new"
test "$(hash /usr/lib/salami/gnss)" = "$(hash ram3/usr/lib/salami/gnss)"
test "$(dpkg-query -W -f='${Version}' modemmanager)" = 1.25.95-1ubuntu1+salami3
verify 14
verify 8
echo 'GEOCLUE_COMPAT_PASS'
