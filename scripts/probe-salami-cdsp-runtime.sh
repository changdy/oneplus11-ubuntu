#!/usr/bin/env bash
# Temporarily start the Salami CDSP using the verified COS15 831 firmware tree.
set -euo pipefail
umask 077

fail() { printf '%s\n' "$1" >&2; exit 1; }

usage() { fail "Usage: sudo bash $0 VERIFIED_CDSP_FIRMWARE_TREE [--require-fastrpc [-- COMMAND [ARG ...]]]"; }
[[ $EUID == 0 && $# -ge 1 ]] || usage
source_tree=$(realpath -e -- "$1")
shift
require_fastrpc=
if (( $# )); then
    [[ $1 == --require-fastrpc ]] || usage
    require_fastrpc=1
    shift
    if (( $# )); then
        [[ $1 == -- && $# -ge 2 ]] || usage
        shift
    fi
fi
tr '\000' '\n' < /sys/firmware/devicetree/base/compatible | grep -Fxq oneplus,salami ||
    fail 'The live device tree does not identify a OnePlus Salami.'

manifest=CDSP-SHA256SUMS

exec {lock}>/run/lock/salami-cdsp-runtime.lock
flock -n "$lock" || fail 'Another Salami CDSP runtime probe holds the lock.'

firmware_path=/sys/module/firmware_class/parameters/path
path_is() {
    # Preserve the sysfs record's trailing newline through command substitution.
    [[ $(cat "$firmware_path" && printf '.') == "$1"$'\n.' ]]
}
path_is '' || fail 'The existing firmware search path override is in use.'
devices=()
for device in /sys/class/remoteproc/remoteproc*; do
    if [[ -r $device/name && $(<"$device/name") == cdsp ]]; then
        devices+=("$device")
    fi
done
[[ ${#devices[@]} == 1 ]] || fail 'Expected exactly one CDSP remoteproc.'
device=${devices[0]}
[[ $(<"$device/firmware") == qcom/sm8550/oneplus/salami/cdsp.mdt ]] ||
    fail 'The selected CDSP firmware name does not match Salami.'
[[ $(<"$device/state") == offline ]] || fail 'The CDSP is not offline.'

if [[ -n $require_fastrpc ]]; then
    platform=$(dirname "$(dirname "$(realpath -e -- "$device")")")
    channel=$(tr -d '\000' < "$platform/of_node/glink-edge/fastrpc/qcom,glink-channels") ||
        fail 'The CDSP FastRPC channel is missing from the device tree.'
    [[ $channel == fastrpcglink-apps-dsp ]] || fail 'Unexpected CDSP FastRPC channel name.'
    platform_name=${platform##*/}
fi

cdsp_channel() {
    local endpoint
    for endpoint in /sys/bus/rpmsg/devices/"$platform_name":glink-edge."$channel".*; do
        if [[ -e $endpoint ]]; then
            printf '%s\n' "$endpoint"
            return
        fi
    done
    return 1
}

cdsp_fastrpc_gone() {
    ! cdsp_channel >/dev/null &&
        [[ ! -e /sys/class/misc/fastrpc-cdsp && ! -e /sys/class/misc/fastrpc-cdsp-secure &&
           ! -e /dev/fastrpc-cdsp && ! -e /dev/fastrpc-cdsp-secure ]]
}

if [[ -n $require_fastrpc ]]; then
    cdsp_fastrpc_gone || fail 'A CDSP FastRPC endpoint already exists.'
fi

stage=$(mktemp -d /run/salami-cdsp-runtime.XXXXXXXX)
path_set=0
start_requested=0
cleanup() {
    local result=$?
    trap - EXIT
    if (( start_requested )); then
        if [[ $(<"$device/state") != offline ]]; then
            printf 'stop\n' > "$device/state" || result=1
        fi
        printf 'CDSP final state: %s\n' "$(<"$device/state")"
        [[ $(<"$device/state") == offline ]] || result=1
        if [[ -n $require_fastrpc ]]; then
            for ((attempt = 0; attempt < 3; attempt++)); do
                if cdsp_fastrpc_gone; then break; fi
                sleep 1
            done
            if cdsp_fastrpc_gone; then
                printf 'CDSP FastRPC endpoints were removed.\n'
            else
                printf 'CDSP FastRPC endpoints remain after stopping.\n' >&2
                result=1
            fi
        fi
    fi
    if (( path_set )); then
        if path_is "$stage"; then
            # The sysfs string setter copies up to NUL. A zero-byte write does nothing.
            printf '\000' > "$firmware_path" || result=1
        fi
        if ! path_is ''; then
            printf 'The firmware search path changed during the probe.\n' >&2
            result=1
        fi
    fi
    rm -rf -- "$stage" || result=1
    exit "$result"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

install -m 600 "$source_tree/$manifest" "$stage/$manifest"
[[ $(sha256sum < "$stage/$manifest") == '11c24f83d6fe2d991f5481ec53c041cd292a66df921eaf4cec9f85b9b96ae672  -' ]] ||
    fail 'The firmware manifest does not match the verified PHB110 COS15 831 payload.'
while read -r _ file; do
    install -D -m 600 "$source_tree/$file" "$stage/$file"
done < "$stage/$manifest"
(cd "$stage" && sha256sum -c --strict --quiet "$manifest")

[[ $(<"$device/state") == offline ]] || fail 'The CDSP state changed during firmware staging.'
path_is '' || fail 'A firmware search path override appeared during staging.'
path_set=1
printf '%s' "$stage" > "$firmware_path"
path_is "$stage" || fail 'The kernel did not accept the temporary firmware path.'
start_requested=1
printf 'start\n' > "$device/state"
for ((sample = 0; sample < 10; sample++)); do
    sleep 1
    state=$(<"$device/state")
    [[ $state == running ]] || fail "The CDSP changed state during observation: $state"
done
printf 'CDSP remained running for 10 seconds.\n'
if [[ -n $require_fastrpc ]]; then
    endpoint=$(cdsp_channel) || fail 'No FastRPC RPMsg device appeared on the CDSP GLINK edge.'
    [[ -L $endpoint/driver && $(basename "$(readlink "$endpoint/driver")") == qcom,fastrpc ]] ||
        fail 'The CDSP GLINK edge appeared, but its FastRPC driver did not bind.'
    [[ -e /sys/class/misc/fastrpc-cdsp && -c /dev/fastrpc-cdsp ]] ||
        fail 'The CDSP FastRPC driver bound without exposing the non-secure character device.'
    printf 'CDSP FastRPC is available on %s as /dev/fastrpc-cdsp.\n' "${endpoint##*/}"
fi

if (( $# )); then
    "$@"
fi
