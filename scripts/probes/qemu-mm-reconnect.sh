#!/usr/bin/env bash
# Two cold boots of a disposable USB disk, no external network or physical devices.
set -euo pipefail
if [[ ${1:-} != --private ]]; then
    exec unshare --mount --propagation private bash "$0" --private "$@"
fi
shift
if [[ $# != 4 ]]; then
    echo "Usage: $0 PHOSH_WORK BUILD_OUTPUT STOCK_ARM64_DEB NEW_LINUX_OUTPUT" >&2
    exit 2
fi
base=$(realpath -e -- "$1")
build=$(realpath -e -- "$2")
stock=$(realpath -e -- "$3")
scratch=$(realpath -m -- "$4")
here=$(cd -- "$(dirname -- "$0")" && pwd)
source "$here/phosh-test-disk.sh"
phosh_test_root
(cd "$build"; sha256sum --strict -c SHA256SUMS)
install -m 644 "$stock" "$fixture/stock.deb"
install -m 644 "$build"/modemmanager_1.25.95-1ubuntu1+salami1_arm64.deb "$fixture/fixed.deb"
install -m 755 "$build/test-netlink" "$fixture/test-netlink"
install -m 755 "$build/test-rmnet" "$fixture/test-rmnet"
sha256sum "$build/package/usr/sbin/ModemManager" | cut -d' ' -f1 > "$fixture/fixed.sha256"
cat > "$fixture/check" <<'GUEST'
#!/usr/bin/env bash
set -Eeuo pipefail
cd /usr/local/libexec/salami-check
trap 'echo "MM_FAIL line=$LINENO"; journalctl -b -u ModemManager --no-pager | tail -30' ERR
trap 'systemctl --no-block poweroff' EXIT
unit=ModemManager.service
stock=1.25.95-1ubuntu1
stock_sha=ce1c22f8225d22c1305d02aea93e157c212dcc8b91c03aad59d7e0b22739625b
fixed_sha=$(<fixed.sha256)
check() {
    local pid
    systemctl is-active --quiet "$unit"
    pid=$(systemctl show -p MainPID --value "$unit")
    test "$pid" -gt 1
    test "$(dpkg-query -W -f='${Version}' modemmanager)" = "$1"
    echo "$2  /proc/$pid/exe" | sha256sum --check --strict
    echo "$2  /usr/sbin/ModemManager" | sha256sum --check --strict
    mmcli -L -J | grep -F '"modem-list"'
    grep -q 'libmm-plugin-generic.so' "/proc/$pid/maps"
    test "$(systemctl show -p NRestarts --value "$unit")" = 0
    test "$(systemctl show -p MainPID --value "$unit")" = "$pid"
    echo "MM_CHECK version=$1 pid=$pid D-Bus and plugin OK"
}
check_links() {
    local before
    before=$(systemctl show -p MainPID --value "$unit")
    timeout 90 ./test-netlink --repeat
    modprobe veth
    modprobe rmnet
    timeout 120 ./test-rmnet
    check "$stock+salami1" "$fixed_sha"
    test "$(systemctl show -p MainPID --value "$unit")" = "$before"
}
systemctl start "$unit"
if [[ ! -e installed ]]; then
    check "$stock" "$stock_sha"
    dpkg -i ./fixed.deb
    check "$stock+salami1" "$fixed_sha"
    check_links
    systemctl restart "$unit"
    check "$stock+salami1" "$fixed_sha"
    touch installed
    echo MM_UPGRADE_PASS
else
    check "$stock+salami1" "$fixed_sha"
    check_links
    dpkg -i ./stock.deb
    check "$stock" "$stock_sha"
    dpkg --audit > audit
    test ! -s audit
    echo MM_ROLLBACK_PASS
fi
GUEST
phosh_test_disk
for phase in UPGRADE ROLLBACK; do
    phosh_test_boot "$phase"
    grep -E 'MM_(CHECK|FAIL|.*_PASS)|RTM_GETLINK' "$phase.log"
    grep -Fq "MM_RMNET_PASS cycles=32 SETLINK=64 deleted-link errors=32" "$phase.log"
    grep -Fq "MM_${phase}_PASS" "$phase.log"
done
