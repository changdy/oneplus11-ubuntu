#!/usr/bin/env bash
# Temporarily enumerate and exercise the PHB110 NFC controller.
set -euo pipefail
umask 077

fail() { printf '%s\n' "$1" >&2; exit 1; }

usage="Usage: sudo bash $0 NFC_RUNTIME_BUNDLE [--identify] [POLL_SECONDS]"
[[ $# -ge 1 && $# -le 3 && $EUID == 0 ]] || fail "$usage"
bundle=$(realpath -e -- "$1")
identify=0
if [[ ${2:-} == --identify ]]; then
    identify=1
    poll_seconds=${3:-20}
    [[ -x $bundle/nfc-identify ]] || fail 'This runtime bundle has no basic identification tool.'
else
    [[ $# -le 2 ]] || fail "$usage"
    poll_seconds=${2:-20}
fi
[[ $poll_seconds =~ ^([1-9]|[1-3][0-9]|40)$ ]] || fail 'Poll duration must be between 1 and 40 seconds.'
tr '\000' '\n' < /sys/firmware/devicetree/base/compatible | grep -Fxq oneplus,salami ||
    fail 'The live device tree does not identify a OnePlus Salami.'
(cd "$bundle" && sha256sum -c --strict --quiet SHA256SUMS)
[[ $(uname -r) == "$(<"$bundle/kernel-release.txt")" ]] || fail 'The running kernel does not match this bundle.'

exec {lock}>/run/lock/salami-nfc-runtime.lock
flock -n "$lock" || fail 'Another Salami NFC runtime probe holds the lock.'

overlay_module=salami_nfc_runtime_overlay
overlay_parameter=/sys/module/$overlay_module/parameters/enabled
nfc_modules=(nfc nci nxp-nci nxp-nci_i2c)
for module in "$overlay_module" "${nfc_modules[@]//-/_}"; do
    [[ ! -d /sys/module/$module ]] || fail "The module $module is already in use."
done

rfkill_loaded=0
overlay_loaded=0
loaded=()
cleanup() {
    local result=$? module
    trap - EXIT
    for module in "${loaded[@]}"; do
        rmmod "$module" || result=1
    done
    if (( overlay_loaded )); then
        if [[ $(<"$overlay_parameter") == Y ]]; then
            printf '0\n' > "$overlay_parameter" || result=1
        fi
        rmmod "$overlay_module" || result=1
    fi
    if (( rfkill_loaded )); then
        rmmod rfkill || result=1
    fi
    exit "$result"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

if [[ ! -d /sys/module/rfkill ]]; then
    insmod "$bundle/rfkill.ko"
    rfkill_loaded=1
fi
for module in "${nfc_modules[@]}"; do
    insmod "$bundle/$module.ko"
    loaded=("${module//-/_}" "${loaded[@]}")
done
insmod "$bundle/$overlay_module.ko"
overlay_loaded=1
printf '1\n' > "$overlay_parameter"

target=/sys/firmware/devicetree/base/soc@0/geniqup@ac0000/i2c@a80000/nfc@28
find_controller() {
    local adapter client path node
    for node in /sys/bus/i2c/devices/*-0028; do
        path=$(readlink -e -- "$node/of_node") || continue
        [[ $path == "$target" ]] || continue
        client=$(readlink -e -- "$node") || continue
        for adapter in /sys/class/nfc/nfc*; do
            path=$(readlink -e -- "$adapter") || continue
            if [[ $path == "$client"/* ]]; then
                printf '%s\n' "${adapter##*/}"
                return 0
            fi
        done
    done
    return 1
}

controller=
for ((attempt = 0; attempt < 10; attempt++)); do
    if controller=$(find_controller); then break; fi
    sleep 1
done
[[ -n $controller ]] || fail 'The PHB110 NFC controller did not register.'
printf 'NCI controller %s registered. Polling for %s seconds.\n' "$controller" "$poll_seconds"
if (( identify )); then
    "$bundle/ndef/ld.so" --library-path "$bundle/ndef/lib" "$bundle/nfc-identify" "$controller" "$poll_seconds"
else
    source "$bundle/nfc-read-tag.sh"
    nfc_read_tag "$controller" "$poll_seconds" "$bundle/ndef"
fi
