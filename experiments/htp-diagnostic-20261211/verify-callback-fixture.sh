#!/usr/bin/env bash
set -euo pipefail

repo=$(cd -- "$(dirname -- "$0")/../.." && pwd)
output=$repo/build/htp-diagnostic-20261211
work=$(mktemp -d /opt/salami-build/htp-callback-fixture.XXXXXXXX)
trap 'rm -rf -- "$work"' EXIT
export TEST_FIXTURE="$work"
driver=$work/driver/qcom,fastrpc
processor=$work/platform/cdsp-controller/remoteproc/remoteproc2
mkdir -p "$work"/{misc,dev,rpmsg,lock} "$driver" \
    "$processor" "$work/platform/cdsp-controller/of_node/glink-edge/fastrpc"
printf 'cdsp\n' >"$processor/name"
printf 'offline\n' >"$processor/state"
printf 'qcom/sm8550/oneplus/salami/cdsp.mdt\n' >"$processor/firmware"
printf 'oneplus,salami\000' >"$work/compatible"
printf 'fastrpcglink-apps-dsp\000' >"$work/platform/cdsp-controller/of_node/glink-edge/fastrpc/qcom,glink-channels"
printf '\n' >"$work/path"
tar -xzf "$repo/build/peripheral-goal-20261210/cdsp-fastrpc-runtime-bundle.tar.gz" -C "$work"

cat >"$work/mock-remoteproc" <<'MOCK'
#!/usr/bin/env bash
set -eu
work=$TEST_FIXTURE
endpoint=$work/rpmsg/cdsp-controller:glink-edge.fastrpcglink-apps-dsp.1.1
if [[ $1 == start ]]; then
    printf 'running\n' >"$2"
    mkdir "$endpoint" "$work/misc/fastrpc-cdsp"
    ln -s "$work/driver/qcom,fastrpc" "$endpoint/driver"
    ln -s /dev/null "$work/dev/fastrpc-cdsp"
else
    printf 'offline\n' >"$2"
    rm "$work/dev/fastrpc-cdsp" "$endpoint/driver"
    rmdir "$endpoint" "$work/misc/fastrpc-cdsp"
fi
MOCK
chmod 755 "$work/mock-remoteproc"

sed \
    -e 's@/sys/firmware/devicetree/base/compatible@$TEST_FIXTURE/compatible@g' \
    -e 's@/sys/class/remoteproc/remoteproc\*@$TEST_FIXTURE/platform/*/remoteproc/remoteproc*@g' \
    -e 's@/sys/module/firmware_class/parameters/path@$TEST_FIXTURE/path@g' \
    -e 's@/sys/bus/rpmsg/devices/@$TEST_FIXTURE/rpmsg/@g' \
    -e 's@/sys/class/misc/@$TEST_FIXTURE/misc/@g' \
    -e 's@/dev/fastrpc-cdsp@$TEST_FIXTURE/dev/fastrpc-cdsp@g' \
    -e 's@/run/lock/@$TEST_FIXTURE/lock/@g' \
    -e 's@/run/salami-cdsp-runtime\.@$TEST_FIXTURE/salami-cdsp-runtime.@g' \
    -e 's@printf '\''start\\n'\'' > "$device/state"@"$TEST_FIXTURE/mock-remoteproc" start "$device/state"@' \
    -e 's@printf '\''stop\\n'\'' > "$device/state"@"$TEST_FIXTURE/mock-remoteproc" stop "$device/state"@' \
    -e 's@printf '\''%s'\'' "$stage" > "$firmware_path"@printf '\''%s\\n'\'' "$stage" > "$firmware_path"@' \
    -e 's@printf '\''\\000'\'' > "$firmware_path"@printf '\''\\n'\'' > "$firmware_path"@' \
    -e 's@    sleep 1$@    sleep 0.01@' \
    "$repo/scripts/probe-salami-cdsp-runtime.sh" >"$work/probe.sh"

check_restored() {
    [[ $(<"$processor/state") == offline && $(<"$work/path") == '' ]]
    [[ ! -e $work/dev/fastrpc-cdsp && ! -e $work/misc/fastrpc-cdsp ]]
    compgen -G "$work/salami-cdsp-runtime.*" >/dev/null && return 1
    return 0
}

callback='test "$1" = "two words" && test -c "$TEST_FIXTURE/dev/fastrpc-cdsp"'
bash "$work/probe.sh" "$work/cdsp-firmware" --require-fastrpc -- bash -ec "$callback" -- 'two words'
check_restored
echo CALLBACK_SUCCESS_CLEANUP_PASS
status=0
bash "$work/probe.sh" "$work/cdsp-firmware" --require-fastrpc -- bash -ec "$callback; exit 37" -- 'two words' || status=$?
[[ $status == 37 ]]
check_restored
echo CALLBACK_FAILURE_CLEANUP_PASS
