#!/usr/bin/env bash
set -euo pipefail

repo=$(cd -- "$(dirname -- "$0")/../.." && pwd)
output=$repo/build/htp-diagnostic-20261211
base=$repo/build/peripheral-goal-20261210
fixture=$(<"$base/cdsp-mdt-qemu-directory.txt")
work=$(mktemp -d /opt/salami-build/htp-callback.XXXXXXXX)
mkdir -p "$work/overlay/fixture"
install -m 644 "$repo/scripts/probe-salami-cdsp-runtime.sh" "$work/overlay/fixture/probe.sh"

guest=$base/test-cdsp-mdt-guest.sh
{
    sed -n '1,/^firmware=/p' "$guest"
    grep -F 'offline() {' "$guest"
    sed -n '/^mock=/,/^endpoint_lifecycle remove &/p' "$guest" | sed '$d'
    cat <<'GUEST'
callback='test "$1" = "two words" && test -c /run/fastrpc-test/dev/fastrpc-cdsp && test "$(cat /sys/class/remoteproc/remoteproc0/state)" = running'
endpoint_lifecycle remove &
endpoint_pid=$!
bash "$mock/probe.sh" /test --require-fastrpc -- bash -ec "$callback" -- 'two words'
wait "$endpoint_pid"
offline
test -z "$(cat "$search")"
test ! -e "$mock/dev/fastrpc-cdsp"
echo CALLBACK_SUCCESS_CLEANUP_PASS

endpoint_lifecycle remove &
endpoint_pid=$!
status=0
bash "$mock/probe.sh" /test --require-fastrpc -- bash -ec "$callback; exit 37" -- 'two words' || status=$?
test "$status" = 37
wait "$endpoint_pid"
offline
test -z "$(cat "$search")"
test ! -e "$mock/dev/fastrpc-cdsp"
echo CALLBACK_FAILURE_CLEANUP_PASS
GUEST
} >"$work/overlay/init"
chmod 755 "$work/overlay/init"
(cd "$work/overlay" && find . -print0 | cpio --null -o --format=newc --quiet) >"$work/overlay.cpio"
timeout 65s qemu-system-aarch64 -machine virt -cpu cortex-a72 -m 1024 -no-reboot -nodefaults -display none -serial stdio \
    -dtb "$fixture/test.dtb" -kernel "$fixture/Image" -initrd "$work/overlay.cpio" </dev/null >"$output/callback-qemu.log"
grep -F CALLBACK_SUCCESS_CLEANUP_PASS "$output/callback-qemu.log"
grep -F CALLBACK_FAILURE_CLEANUP_PASS "$output/callback-qemu.log"
