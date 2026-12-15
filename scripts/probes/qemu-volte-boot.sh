#!/usr/bin/env bash
# Two cold boots of a disposable USB disk, no external network or physical devices.
set -euo pipefail
if [[ ${1:-} != --private ]]; then
    exec unshare --mount --propagation private bash "$0" --private "$@"
fi
shift
if [[ $# != 4 ]]; then
    echo "Usage: $0 PHOSH_WORK BUILD_OUTPUT 81VOLTD_DROP_IN NEW_LINUX_OUTPUT" >&2
    exit 2
fi
base=$(realpath -e -- "$1")
build=$(realpath -e -- "$2")
dropin=$(realpath -e -- "$3")
scratch=$(realpath -m -- "$4")
here=$(cd -- "$(dirname -- "$0")" && pwd)
source "$here/phosh-test-disk.sh"
(cd "$build"; sha256sum --strict -c SHA256SUMS)
phosh_test_root
install -m 0644 "$dropin" "$units/81voltd.service.d/65-salami.conf"
bash "$here/../stage-salami-ims-boot.sh" root
if [[ -x $build/package/usr/lib/salami/gnss ]]; then
    SALAMI_MM_GNSS=1 bash "$here/../stage-mm-reconnect.sh" root "$build" "$scratch/gnss.sha256"
    cmp "$build/package/usr/sbin/ModemManager" root/usr/sbin/ModemManager
    cmp "$build/package/usr/lib/salami/gnss" root/usr/lib/salami/gnss
else
    install -m 0755 "$build/package/usr/sbin/ModemManager" root/usr/sbin/ModemManager
fi
sha256sum root/usr/sbin/ModemManager
unlink "$units/ModemManager.service.wants/81voltd.service"
cat > "$units/81voltd.service.d/99-test.conf" <<'TEST'
[Service]
ExecStart=
ExecStart=/usr/bin/sleep 240
BindReadOnlyPaths=/usr/local/libexec/salami-check/mmcli:/usr/bin/mmcli
TEST
cat > "$fixture/mmcli" <<'STUB'
#!/bin/sh
test "$*" = "-m any -K --timeout=3" || exit 11
test -e /run/test-registration || exit 1
echo "modem.generic.state-failed-reason : connected"
echo "modem.generic.state             : $(cat /run/test-registration)"
STUB
chmod 755 "$fixture/mmcli"
cat > "$fixture/check" <<'GUEST'
#!/usr/bin/env bash
set -Eeuo pipefail
cd /usr/local/libexec/salami-check
trap 'echo "IMS_FAIL line=$LINENO"; systemctl status 81voltd.service || :; journalctl -b -u ModemManager -u 81voltd --no-pager | tail -25' ERR
trap 'systemctl --no-block poweroff' EXIT
v=81voltd.service
m=ModemManager.service
marker=/var/lib/rmtfs/.salami-mobile-ready
link=/etc/systemd/system/ModemManager.service.wants/81voltd.service
mkdir -p /var/lib/rmtfs
check_ui() {
    systemctl --quiet is-active "$m"
    systemctl show "$m" -p Wants --value | grep -wqF "$v"
    systemctl show "$v" -p After --value | grep -wqF "$m"
    systemctl show "$v" -p BindsTo --value | grep -wqF "$m"
    test "$(systemctl show "$v" -p PrivateNetwork --value)" = no
    test "$(readlink "$link")" = /usr/lib/systemd/system/81voltd.service
    test "$(systemctl show "$m" -p NRestarts --value)" = 0
}
if test ! -f installed; then
    test ! -e "$marker"
    systemctl start "$m"
    old=$(systemctl show "$m" -p MainPID --value)
    systemctl add-wants "$m" "$v"
    systemctl daemon-reload
    check_ui
    systemctl start "$m"
    sleep 1
    test "$(systemctl show "$v" -p ConditionResult --value)" = no
    test "$(systemctl show "$v" -p ActiveState --value)" = inactive
    test "$(systemctl show "$m" -p MainPID --value)" = "$old"
    echo "IMS_GUARD_PASS not ready, no start; unchanged ModemManager PID"
    touch "$marker"
    touch installed
    echo IMS_SETUP_PASS
else
    test -f "$marker"
    systemctl start "$m"
    check_ui
    sleep 2
    test "$(systemctl show "$v" -p ActiveState --value)" = activating
    echo connecting >/run/test-registration
    sleep 2
    test "$(systemctl show "$v" -p ActiveState --value)" = activating
    echo registered >/run/test-registration
    sleep 1
    echo connecting >/run/test-registration
    sleep 3
    test "$(systemctl show "$v" -p ActiveState --value)" = activating
    echo connected >/run/test-registration
    # The first connected launch also waits for the new data call to settle.
    sleep 4
    test "$(systemctl show "$v" -p ActiveState --value)" = activating
    sleep 8
    systemctl is-active --quiet "$v"
    # Type=exec reports a successful exec before the interpreter reaches
    # main(). Keep the 81voltd deadline above, then wait for the separate job.
    for attempt in {1..40}; do
        if test -d /run/salami-ims-boot/checked; then break; fi
        if systemctl is-failed --quiet salami-ims-boot.service; then exit 1; fi
        sleep .25
    done
    test -d /run/salami-ims-boot/checked
    echo "IMS_CHECK_STARTED attempt=$attempt"
    echo "IMS_DELAY_PASS modem not present, unstable, then connected and settled"
    systemctl stop "$m"
    test "$(systemctl show "$v" -p ActiveState --value)" = inactive
    echo registered >/run/test-registration
    systemctl start "$m"
    sleep 5
    systemctl is-active --quiet "$v"
    echo "IMS_NO_DATA_PASS registered with data off after MM stop/start"
    systemctl stop "$m"
    echo disabled >/run/test-registration
    systemctl start "$m"
    sleep 3
    test "$(systemctl show "$v" -p ActiveState --value)" = activating
    sleep 45
    systemctl is-active --quiet "$v"
    check_ui
    echo "IMS_TIMEOUT_PASS starts after 45s, MM stays active"
    systemctl stop "$m"
    unlink "$link"
    systemctl daemon-reload
    systemctl start "$m"
    sleep 1
    test "$(systemctl show "$v" -p ActiveState --value)" = inactive
    echo IMS_ROLLBACK_PASS
fi
GUEST
phosh_test_disk
for phase in SETUP ROLLBACK; do
    phosh_test_boot "$phase"
    grep -aE 'IMS_|81voltd.*(warning|parse|failed)' "$phase.log" || :
    grep -aFq "IMS_${phase}_PASS" "$phase.log"
done
