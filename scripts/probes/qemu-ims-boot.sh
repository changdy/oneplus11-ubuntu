#!/usr/bin/env bash
# Real systemd jobs, journal, sandbox, boot timing and ModemManager. No RF hardware.
set -euo pipefail
if [[ ${1:-} != --private ]]; then
    exec unshare --mount --propagation private bash "$0" --private "$@"
fi
shift
[[ $# == 2 || $# == 3 ]] || { echo "Usage: $0 PHOSH_WORK NEW_LINUX_OUTPUT [GNSS_BUILD]" >&2; exit 2; }
base=$(realpath -e -- "$1")
scratch=$(realpath -m -- "$2")
here=$(cd -- "$(dirname -- "$0")" && pwd)
source "$here/phosh-test-disk.sh"
if [[ $# == 3 ]]; then gnss=$(realpath -e -- "$3"); fi
phosh_test_root
if [[ $# == 3 ]]; then
    SALAMI_MM_GNSS=1 bash "$here/../stage-mm-reconnect.sh" root "$gnss" "$scratch/gnss.sha256"
    cmp "$gnss/package/usr/sbin/ModemManager" root/usr/sbin/ModemManager
    cmp "$gnss/package/usr/lib/salami/gnss" root/usr/lib/salami/gnss
    sha256sum root/usr/sbin/ModemManager | cut -d' ' -f1 > "$fixture/mm.digest"
fi
bash "$here/../stage-salami-ims-boot.sh" root
install -m 0644 "$here/../../config/salami-81voltd.conf" "$units/81voltd.service.d/65-salami.conf"
mkdir -p "$units/salami-ims-boot.service.d"
cat > "$units/81voltd.service.d/99-test.conf" <<'UNIT'
[Service]
ExecStart=
ExecStart=/usr/local/libexec/salami-check/daemon
BindReadOnlyPaths=/usr/local/libexec/salami-check/mmcli:/usr/bin/mmcli
ReadWritePaths=/run/ims-test
UNIT
cat > "$units/salami-ims-boot.service.d/99-test.conf" <<'UNIT'
[Service]
BindReadOnlyPaths=/usr/local/libexec/salami-check/mmcli:/usr/bin/mmcli
BindReadOnlyPaths=/usr/local/libexec/salami-check/busctl:/usr/bin/busctl
BindReadOnlyPaths=/usr/local/libexec/salami-check/query:/usr/lib/salami/ims-boot/check-ims
UNIT
cat > "$fixture/daemon" <<'STUB'
#!/bin/sh
echo started >> /run/ims-test/starts
if test -f /run/ims-test/healthy || test "$(wc -l < /run/ims-test/starts)" -gt 1; then
    touch /run/ims-test/registered
else
    echo 'Failed to connect: Call failed: internal error: call-already-present'
fi
exec /usr/bin/sleep infinity
STUB
cat > "$fixture/mmcli" <<'STUB'
#!/bin/sh
modem=/org/freedesktop/ModemManager1/Modem/4
case "$*" in
    "-m any -K --timeout=3") echo 'modem.generic.state : connected';;
    "-L -J --timeout=3") echo "{\"modem-list\":[\"$modem\"]}";;
    "-m $modem -J --timeout=3") echo '{"modem":{"generic":{"state":"connected"}}}';;
    *) exit 11;;
esac
STUB
cat > "$fixture/busctl" <<'STUB'
#!/bin/sh
test "$*" = "--system --auto-start=no --timeout=3s get-property org.freedesktop.ModemManager1 /org/freedesktop/ModemManager1/Modem/4 org.freedesktop.ModemManager1.Modem.Voice Calls" || exit 11
if test -e /run/ims-test/busy; then echo 'ao 1 "/call"'; else echo 'ao 0'; fi
STUB
cat > "$fixture/query" <<'STUB'
import os, sys
assert sys.argv[1:] == ["--pdp", "--settings"]
if os.path.exists("/run/ims-test/registered"):
    print("registration: registered")
else:
    print("registration: unregistered\nIMS data session: inactive")
    print("voice service: not reported\nSMS service: not reported")
    print("IMS voice setting: enabled\nIMS service setting: not reported")
STUB
chmod 755 "$fixture"/{daemon,mmcli,busctl,query}
cat > "$fixture/check" <<'GUEST'
#!/usr/bin/env bash
set -Eeuo pipefail
cd /usr/local/libexec/salami-check
v=81voltd.service
m=ModemManager.service
s=salami-ims-boot.service
trap 'echo "IMS_FAIL line=$LINENO"; systemctl status "$s" "$v" || :; journalctl -b -u "$s" -u "$v" --no-pager | tail -35' ERR
trap 'systemctl --no-block poweroff' EXIT
marker=/var/lib/rmtfs/.salami-mobile-ready
mkdir -p /var/lib/rmtfs /run/ims-test
test ! -e /run/salami-ims-boot/checked
if test ! -f phase; then
    test ! -e "$marker"
    systemctl start "$m"
    systemctl start "$v" "$s"
    test "$(systemctl show "$s" -p ConditionResult --value)" = no
    test ! -e /run/ims-test/starts
    echo IMS_MARKER_PASS
    touch "$marker"
    echo RETRY >phase
fi
phase=$(cat phase)
case "$phase" in
    RETRY) expected='registered after retry'; count=2; echo BUSY >phase;;
    BUSY) touch /run/ims-test/busy; expected='stopped on busy or unavailable state'; count=1; echo HEALTHY >phase;;
    HEALTHY) touch /run/ims-test/healthy; expected='registered without retry'; count=1;;
esac
systemctl start "$m"
pid=$(systemctl show "$m" -p MainPID --value)
test "$pid" -gt 1
if test -f mm.digest; then
    test "$(dpkg-query -W -f='${Version}' modemmanager)" = "1.25.95-1ubuntu1+salami3"
    test -x /usr/lib/salami/gnss
    echo "$(cat mm.digest)  /proc/$pid/exe" | sha256sum --strict -c -
fi
for i in {1..160}; do
    if journalctl -q -b -u "$s" -o cat --no-pager | grep -Fq "IMS boot: $expected"; then break; fi
    sleep 1
done
journalctl -q -b -u "$s" -o cat --no-pager | grep -F "IMS boot: $expected"
test -d /run/salami-ims-boot/checked
systemctl start "$s"
sleep 2
test "$(systemctl show "$s" -p ConditionResult --value)" = no
test "$(systemctl show "$s" -p Result --value)" = success
test "$(wc -l < /run/ims-test/starts)" = "$count"
systemctl is-active --quiet "$v"
test "$(systemctl show "$m" -p MainPID --value)" = "$pid"
test "$(systemctl show "$m" -p NRestarts --value)" = 0
echo "IMS_${phase}_PASS starts=$count"
GUEST
phosh_test_disk
for phase in RETRY BUSY HEALTHY; do
    phosh_test_boot "$phase"
    grep -aE 'IMS_|IMS boot:|81voltd.*(warning|parse|failed)' "$phase.log" || :
    grep -aFq "IMS_${phase}_PASS" "$phase.log"
done
