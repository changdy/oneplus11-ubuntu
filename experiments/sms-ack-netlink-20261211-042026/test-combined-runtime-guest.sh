#!/usr/bin/env bash
set -Eeuo pipefail
trap 'printf "WMS_RUNTIME_FAIL line %s\n" "$LINENO"' ERR
trap 'systemctl --no-block poweroff' EXIT

case_dir=/usr/local/libexec/wms-ims-ack-fixture
runner=$case_dir/runner
unit=ModemManager.service
stock=/usr/sbin/ModemManager
stage=/run/salami-wms-ims-ack
dropin=/run/systemd/system/$unit.d/99-salami-wms-ims-ack.conf
timer=salami-wms-ims-ack-restore.timer
digest_of() { sha256sum "$1" | cut -d ' ' -f1; }
pid() { systemctl show -p MainPID --value "$unit"; }

systemctl start "$unit"
test "$(dpkg-query -W -f='${Version}' modemmanager)" = 1.25.95-1ubuntu1
stock_digest=$(digest_of "$stock")
candidate_digest=$(digest_of "$case_dir/ModemManager")

verify_stock() {
    [[ $(digest_of "$stock") == "$stock_digest" ]]
    [[ $(digest_of "/proc/$(pid)/exe") == "$stock_digest" ]]
    [[ ! -e $dropin && ! -L $dropin && ! -d $stage ]]
    ! systemctl is-active --quiet "$timer"
    mmcli -L -J | grep -Fq '"modem-list"'
    if tr '\000' '\n' < "/proc/$(pid)/environ" | grep -q '^MM_SALAMI_SMS_WMS_TRIAL='; then
        return 1
    fi
}

verify_candidate() {
    [[ $(digest_of "$stock") == "$stock_digest" ]]
    [[ $(digest_of "/proc/$(pid)/exe") == "$candidate_digest" ]]
    grep -Eq '/usr/sbin/ModemManager ro([, ])' "/proc/$(pid)/mountinfo"
    systemctl is-active --quiet "$timer"
    mmcli -L -J | grep -Fq '"modem-list"'
}

verify_stock
if bash "$runner" start "$case_dir/ModemManager" "$stock_digest" 30; then
    exit 1
fi
verify_stock
echo 'WMS_RUNTIME: rejected a wrong candidate digest with no service changes'

bash "$runner" start "$case_dir/ModemManager" "$candidate_digest" 45
verify_candidate
echo 'WMS_RUNTIME: real candidate owns the D-Bus name from a read-only service mount'
touch /run/simulate-wms-gsm-disconnected
for _ in {1..120}; do
    [[ ! -d $stage ]] && break
    sleep 1
done
verify_stock
test -e /run/simulate-wms-gsm-reactivated
test "$(cat /run/simulate-wms-gsm-probes)" -gt 3
echo 'WMS_RUNTIME: timer restored the installed daemon and brought back the original GSM profile'

bash "$runner" start "$case_dir/ModemManager" "$candidate_digest" 120
verify_candidate
bash "$runner" stop
verify_stock
echo 'WMS_RUNTIME: explicit stop restored the installed daemon and disarmed the timer'

printf 'invalid executable\n' > /run/invalid-wms-candidate
if bash "$runner" start /run/invalid-wms-candidate "$(digest_of /run/invalid-wms-candidate)" 50; then
    exit 1
fi
verify_stock
echo 'WMS_RUNTIME: candidate startup failure restored the installed daemon'
echo SALAMI_WMS_IMS_ACK_RUNTIME_QEMU_PASS
