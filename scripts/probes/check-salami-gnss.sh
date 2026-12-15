#!/usr/bin/env bash
# Inspect the Salami location stack without requesting a position or changing policy.
set -uo pipefail
export LC_ALL=C

if ! grep -zFqx 'oneplus,salami' /proc/device-tree/compatible; then
    echo 'Expected OnePlus 11 (salami)' >&2
    exit 1
fi

date --iso-8601=seconds
uname -r
dpkg-query -W -f='${binary:Package} ${Version}\n' modemmanager libqmi-glib5 libqmi-utils geoclue-2.0
systemctl show ModemManager 81voltd geoclue -p Id -p ActiveState -p NRestarts
printf 'Desktop location enabled for this user: '
gsettings get org.gnome.system.location enabled

# Check the running manager only. Print source names, never the location payload.
if systemctl is-active --quiet ModemManager; then
    timeout 8 mmcli -m any --location-status -K |
        grep -E '^modem\.location\.(capabilities|enabled)\.' ||
        echo 'ModemManager location status unavailable' >&2
else
    echo 'ModemManager inactive, skipping its location query'
fi

# This phone uses QRTR node 0. Ports are allocated at runtime.
if ! services=$(timeout 5 qrtr-lookup 16); then
    echo 'QRTR lookup failed' >&2
    exit 1
fi
printf '%s\n' "$services"
if ! awk '$1 == 16 && $2 == 2 && $4 == 0 { found=1 } END { exit !found }' <<<"$services"; then
    echo 'QMI LOC v2 not advertised on node 0' >&2
    exit 1
fi

# A modem can support only a subset of these independent queries.
answered=0
for query in --loc-get-engine-lock --loc-get-operation-mode \
             --loc-get-nmea-types --loc-get-predicted-orbits-data-validity; do
    printf '\n%s\n' "$query"
    if timeout 12 qmicli -d qrtr://0 "$query"; then
        answered=1
    else
        printf 'Query unavailable (exit %s)\n' "$?" >&2
    fi
done
exit $((1 - answered))
