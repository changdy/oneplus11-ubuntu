#!/usr/bin/env bash
# Observe the alert slider through a temporary Hall device-tree overlay.
set -euo pipefail
umask 077

fail() { printf '%s\n' "$1" >&2; exit 1; }
[[ $# -ge 1 && $# -le 2 && $EUID == 0 ]] || fail "Usage: sudo bash $0 HALL_RUNTIME_BUNDLE [OBSERVE_SECONDS|--prepare|--release]"
bundle=$(realpath -e -- "$1")
observe_seconds=${2:-15}
owner=/run/salami-hall-slider/overlay
case "$observe_seconds" in
    --prepare|--release) ;;
    *) [[ $observe_seconds =~ ^([1-9]|[1-3][0-9]|40)$ ]] || fail 'Observation must be between 1 and 40 seconds.' ;;
esac
tr '\000' '\n' < /sys/firmware/devicetree/base/compatible | grep -Fxq oneplus,salami ||
    fail 'The live device tree does not identify a OnePlus Salami.'
exec {lock}>/run/lock/salami-hall-runtime.lock
flock -n "$lock" || fail 'Another Salami Hall runtime probe holds the lock.'

overlay_module=salami_hall_runtime_overlay
parameter=/sys/module/$overlay_module/parameters/enabled
hall_modules=(salami_hall_identify ist8801_hall mxm1120_slider)

remove_overlay() {
    if [[ -r $parameter ]]; then
        if [[ $(<"$parameter") == Y ]]; then
            printf '0\n' > "$parameter" || return 1
        fi
        rmmod "$overlay_module" || return 1
    fi
}

# ExecStopPost also runs after a failed start. Never detach another probe's
# overlay or the nodes of a driver that failed to stop.
if [[ $observe_seconds == --release ]]; then
    [[ -f $owner ]] || exit 0
    for module in "${hall_modules[@]}"; do
        [[ ! -d /sys/module/$module ]] || fail "Retaining overlay while $module is loaded."
    done
    remove_overlay
    rm -f "$owner"
    exit 0
fi

(cd "$bundle" && sha256sum -c --strict --quiet SHA256SUMS)
[[ $(uname -r) == "$(<"$bundle/kernel-release.txt")" ]] || fail 'The running kernel does not match this bundle.'
for module in "$overlay_module" "${hall_modules[@]}"; do
    [[ ! -d /sys/module/$module ]] || fail "The module $module is already in use."
done

cleanup() {
    local result=$? module
    trap - EXIT
    for module in "${hall_modules[@]}"; do
        if [[ -d /sys/module/$module ]] && ! rmmod "$module"; then
            printf 'Hall module %s remains loaded; retaining its device-tree nodes\n' "$module" >&2
            exit 1
        fi
    done
    remove_overlay || result=1
    exit "$result"
}
insmod "$bundle/$overlay_module.ko"
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
printf '1\n' > "$parameter"

provider=/sys/firmware/devicetree/base/soc@0/rsc@17a00000/salami-hall-regulators
rail_present() {
    local node
    for node in /sys/class/regulator/regulator.*; do
        [[ -r $node/name && $(<"$node/name") == "$2" ]] || continue
        [[ $(readlink -e -- "$node/of_node") == "$provider/$1" ]] && return 0
    done
    return 1
}
for ((attempt = 0; attempt < 20; attempt++)); do
    if rail_present ldo1 salami-l1b-hall && rail_present ldo2 salami-l2b-hall; then
        break
    fi
    sleep 1
done
rail_present ldo1 salami-l1b-hall && rail_present ldo2 salami-l2b-hall ||
    fail 'The two regulators did not register from the temporary Hall provider.'
printf 'Both Hall regulators registered from the temporary provider\n'

if [[ $observe_seconds == --prepare ]]; then
    # Hand over to the regular salami-hall-slider.service pair selector.
    touch "$owner"
    trap - EXIT HUP INT TERM
    exit 0
fi

source "$bundle/hall-slider-probe.sh"
hall_slider_session "$bundle" "$observe_seconds" ''
