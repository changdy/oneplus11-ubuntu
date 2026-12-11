#!/usr/bin/env bash
# Observe the alert slider through a temporary Hall device-tree overlay.
set -euo pipefail
umask 077

fail() { printf '%s\n' "$1" >&2; exit 1; }
[[ $# -ge 1 && $# -le 2 && $EUID == 0 ]] || fail "Usage: sudo bash $0 HALL_RUNTIME_BUNDLE [OBSERVE_SECONDS]"
bundle=$(realpath -e -- "$1")
observe_seconds=${2:-15}
[[ $observe_seconds =~ ^([1-9]|[1-3][0-9]|40)$ ]] || fail 'Observation must be between 1 and 40 seconds.'
tr '\000' '\n' < /sys/firmware/devicetree/base/compatible | grep -Fxq oneplus,salami ||
    fail 'The live device tree does not identify a OnePlus Salami.'
(cd "$bundle" && sha256sum -c --strict --quiet SHA256SUMS)
[[ $(uname -r) == "$(<"$bundle/kernel-release.txt")" ]] || fail 'The running kernel does not match this bundle.'

exec {lock}>/run/lock/salami-hall-runtime.lock
flock -n "$lock" || fail 'Another Salami Hall runtime probe holds the lock.'

overlay_module=salami_hall_runtime_overlay
parameter=/sys/module/$overlay_module/parameters/enabled
hall_modules=(salami_hall_identify ist8801_hall mxm1120_slider)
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
    if [[ -r $parameter ]]; then
        if [[ $(<"$parameter") == Y ]] && ! printf '0\n' > "$parameter"; then
            printf 'Hall overlay removal failed\n' >&2
            exit 1
        fi
        rmmod "$overlay_module" || result=1
    fi
    exit "$result"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
insmod "$bundle/$overlay_module.ko"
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
for ((attempt = 0; attempt < 8; attempt++)); do
    if rail_present ldo1 salami-l1b-hall && rail_present ldo2 salami-l2b-hall; then
        break
    fi
    sleep 1
done
rail_present ldo1 salami-l1b-hall && rail_present ldo2 salami-l2b-hall ||
    fail 'The two regulators did not register from the temporary Hall provider.'
printf 'Both Hall regulators registered from the temporary provider\n'

source "$bundle/hall-slider-probe.sh"
hall_slider_session "$bundle" "$observe_seconds" ''
