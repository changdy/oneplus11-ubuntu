#!/bin/sh
set -eu

trial=/run/salami-voice-ram
unit=salami-voice-ram-return
ims=/usr/lib/salami/check-ims

[ "$(tr -d '\000' </sys/firmware/devicetree/base/model)" = 'OnePlus 11 (salami)' ]
[ "$(uname -r)" = 7.3.5-salami-phosh-adsp-voice ]
[ "$(cat "$trial/boot-id")" = phb110-voice-ram-20261206T035440Z ]
"$1" arm

printf '%s\n' 'FIELD: OnePlus 11 is running the requested temporary build'
systemctl show "$unit.timer" -p ActiveState -p NextElapseUSecMonotonic
if [ -r /proc/asound/pcm ]; then
    sed -n '/MultiMedia5 Playback\|MultiMedia6 Capture/p' /proc/asound/pcm
fi
sample=0
while [ "$sample" -lt 16 ]; do
    sample=$((sample + 1))
    read -r uptime _ </proc/uptime
    printf 'FIELD: sample %s, uptime %s seconds\n' "$sample" "$uptime"
    systemctl show 81voltd.service -p LoadState -p ActiveState -p SubState -p ConditionResult -p Result -p ExecMainStatus -p NRestarts
    if [ -x /usr/bin/qrtr-lookup ]; then
        timeout 4 qrtr-lookup | awk '$1 == 770 && $2 == 1 && $3 == 0 { print "FIELD: QRTR DCM service 770 published"; found=1 } END { if (!found) print "FIELD: QRTR DCM service 770 not seen" }'
    fi
    ims_state=$(timeout 12 "$ims" --pdp --block --settings || :)
    printf '%s\n' "$ims_state"
    journalctl -b --no-pager -o short-monotonic -u 81voltd.service |
        awk '
            /DCM-TRACE / {
                if (!seen[$0]++) print
                next
            }
            /Failed to create connection manager:/ { stage = "connection manager initialization" }
            /Failed to create IMSD server:/ { stage = "DCM server initialization" }
            /ModemManager QRTR modem not detected on startup/ { stage = "QRTR modem absent at startup" }
            /Deferring connection until ModemManager QRTR modem/ { stage = "activation queued for QRTR modem" }
            /IMSD Start Connection: modem not present/ { stage = "activation requested without modem" }
            /[Ff]ailed to create bearer:/ { stage = "bearer creation failed" }
            /Failed to connect:/ { stage = "bearer connect failed" }
            stage != "" {
                reason = ""
                if (match($0, /Core\.Cancelled|Core\.WrongState|call-already-present|prefix-unavailable|pdn-ipv4-call-disallowed|pdn-ipv6-call-disallowed|network-failure|InvalidArgument|Address family not supported/)) {
                    reason = " (" substr($0, RSTART, RLENGTH) ")"
                }
                print substr($0, 1, index($0, "]")) " FIELD: 81voltd " stage reason
                stage = ""
            }
        ' |
        tail -n 30
    if [ "${uptime%.*}" -le 123 ] &&
        printf '%s\n' "$ims_state" | grep -Fxq 'registration: unregistered'; then
        if [ -n "${2:-}" ]; then
            if [ ! -e "$trial/ims-retry-attempted" ]; then
                timeout 40 /usr/bin/python3 "$2" || :
            fi
        elif [ "$sample" = 3 ]; then
            printf '%s\n' 'FIELD: starting the 8-second local voice DSP loopback'
            if timeout 22 /usr/lib/salami/voice-audio --loopback --seconds 8; then
                printf '%s\n' 'FIELD: local voice DSP loopback completed'
            else
                printf '%s\n' 'FIELD: local voice DSP loopback did not complete'
            fi
        fi
    fi
    if [ "${uptime%.*}" -ge 151 ]; then
        break
    fi
    if [ -n "${2:-}" ] && [ ! -e "$trial/ims-retry-attempted" ]; then
        sleep 8
    else
        sleep 17
    fi
done

journalctl -b --no-pager -o short-monotonic -u salami-ims-boot-observe.service |
    awk '/IMS boot snapshot|Observed [0-9]+ IMSA|registration:|IMS data session:|VoLTE .*restriction:/' |
    tail -n 30
