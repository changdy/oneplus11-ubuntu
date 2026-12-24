#!/bin/bash
# The Hall condition and early SSC must agree on the entire notes/DT tuple.
set -euo pipefail
cd -P "$(dirname "$0")"
notes=$(sha256sum /sys/kernel/notes)
while read -r name kernel pair boot sectors edges block page; do
    [[ ${notes%% *} == "$kernel" ]] || continue
    printf '%s %s\0' "$kernel" "$pair" |
        cmp -s - /sys/firmware/devicetree/base/oneplus,salami-voice-pair || break
    if [[ ${1:-} == --display ]]; then
        printf '%s %s %s %s\n' "$sectors" "$edges" "$block" "$page"
    fi
    exit 0
done <boards
echo 'No matching PHB110 mobile kernel and DT. Check the upgrade bundle.' >&2
exit 1
