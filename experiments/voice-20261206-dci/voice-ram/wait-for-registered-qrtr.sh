#!/bin/sh
set -eu
export LC_ALL=C

last_ready=
for attempt in $(seq 1 42); do
    modems=$(timeout 3 mmcli -L -K 2>/dev/null) || modems=
    modem=$(printf '%s\n' "$modems" |
        awk '$1 == "modem-list.value[1]" { path=$3 } $1 == "modem-list.length" { count=$3 }
            END { if (count == 1 && path ~ /^\/org\/freedesktop\/ModemManager1\/Modem\/[0-9]+$/) print path }')
    if [ -n "$modem" ]; then
        fields=$(timeout 3 mmcli -m "$modem" -K 2>/dev/null) || fields=
        if printf '%s\n' "$fields" | awk '
            $1 == "modem.generic.primary-port" { port=$3 }
            $1 == "modem.generic.state" { state=$3 }
            $1 == "modem.3gpp.registration-state" { registration=$3 }
            END { exit !(port == "qrtr0" && (state == "registered" || state == "connected") &&
                (registration == "home" || registration == "roaming")) }
        '; then
            if [ "$last_ready" = "$modem" ]; then
                printf '%s\n' 'VOLTE_WAIT: QRTR modem is registered and stable'
                exit 0
            fi
            last_ready=$modem
            sleep 1
            continue
        fi
    fi
    last_ready=
    sleep 1
done
printf '%s\n' 'VOLTE_WAIT: QRTR modem did not reach stable network registration' >&2
exit 1
