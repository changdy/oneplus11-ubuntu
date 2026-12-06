#!/bin/sh
set -eu
umask 077

report=/run/evidence/hall-slider.txt
. /hall/hall-slider-probe.sh

status=0
if tr '\000' '\n' < /proc/device-tree/compatible | grep -Fxq oneplus,salami; then
    hall_probe_slider 25 "$report.tmp" || status=$?
else
    printf 'Hall slider capture skipped on non-Salami hardware\n' > "$report.tmp"
fi
printf 'Hall slider capture status %s\n' "$status" >> "$report.tmp"
mv "$report.tmp" "$report"
while IFS= read -r line; do printf 'salami: %s\n' "$line" > /dev/kmsg; done < "$report"
exit "$status"
