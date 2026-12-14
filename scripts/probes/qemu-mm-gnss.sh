#!/usr/bin/env bash
# Exercise the internal phone's upgrade and rollback inside a disposable ARM64 guest.
set -euo pipefail
if [[ ${1:-} != --private ]]; then
    exec unshare --mount --propagation private bash "$0" --private "$@"
fi
shift
if [[ $# != 4 ]]; then
    echo "Usage: $0 PHOSH_WORK GNSS_BUILD SALAMI1_DEB NEW_LINUX_OUTPUT" >&2
    exit 2
fi
base=$(realpath -e -- "$1")
build=$(realpath -e -- "$2")
previous=$(realpath -e -- "$3")
scratch=$(realpath -m -- "$4")
here=$(cd -- "$(dirname -- "$0")" && pwd)
source "$here/phosh-test-disk.sh"
(cd "$build"; sha256sum --strict -c SHA256SUMS)
phosh_test_root
install -m 644 "$previous" "$fixture/before.deb"
install -m 644 "$build"/modemmanager_1.25.95-1ubuntu1+salami3_arm64.deb "$fixture/after.deb"
install -m 755 "$build/test-rmnet" "$fixture/test-rmnet"
sha256sum "$build/package/usr/sbin/ModemManager" | cut -d' ' -f1 > "$fixture/after.sha256"
install -Dm644 "$here/test-salami-gnss.py" "$fixture/probes/test-salami-gnss.py"
cat > "$fixture/check" <<'GUEST'
#!/usr/bin/env bash
set -Eeuo pipefail
cd /usr/local/libexec/salami-check
trap 'echo "GNSS_FAIL line=$LINENO"; journalctl -b -u ModemManager --no-pager | tail -20' ERR
trap 'systemctl --no-block poweroff' EXIT
unit=ModemManager.service
before=3064a0ca6815308e25034c4e1a62afc536f333039d302c291bd0ec96ecd6a977
after=$(<after.sha256)
check() {
    local pid
    systemctl is-active --quiet "$unit"
    pid=$(systemctl show -p MainPID --value "$unit")
    test "$(dpkg-query -W -f='${Version}' modemmanager)" = "1.25.95-1ubuntu1+salami$1"
    echo "$2  /proc/$pid/exe" | sha256sum --check --strict
    echo "$2  /usr/sbin/ModemManager" | sha256sum --check --strict
    mmcli -L -J | grep -F '"modem-list"'
    test "$(systemctl show -p NRestarts --value "$unit")" = 0
    if [[ $1 == 3 ]]; then
        test -x /usr/lib/salami/gnss
        cp /usr/lib/salami/gnss salami-gnss.py
        python3 -B probes/test-salami-gnss.py
        if /usr/lib/salami/gnss --seconds 1 >guest-check.log 2>&1; then exit 1; fi
        grep -q 'Expected OnePlus 11' guest-check.log
        modprobe veth
        modprobe rmnet
        timeout 120 ./test-rmnet
        test "$(systemctl show -p MainPID --value "$unit")" = "$pid"
    else
        test ! -e /usr/lib/salami/gnss
    fi
    echo "GNSS_CHECK salami$1 pid=$pid"
}
systemctl start "$unit"
if [[ ! -e installed ]]; then
    dpkg -i ./before.deb
    check 1 "$before"
    dpkg -i ./after.deb
    check 3 "$after"
    touch installed
    echo GNSS_UPGRADE_PASS
else
    check 3 "$after"
    dpkg -i ./before.deb
    check 1 "$before"
    dpkg --audit > audit
    test ! -s audit
    echo GNSS_ROLLBACK_PASS
fi
GUEST
phosh_test_disk
for phase in UPGRADE ROLLBACK; do
    phosh_test_boot "$phase"
    grep -E 'GNSS_(CHECK|FAIL|.*_PASS)|MM_RMNET_PASS' "$phase.log"
    grep -Fq 'MM_RMNET_PASS cycles=32 SETLINK=64 deleted-link errors=32' "$phase.log"
    grep -Fq "GNSS_${phase}_PASS" "$phase.log"
done
