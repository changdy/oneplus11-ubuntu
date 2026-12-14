#!/bin/sh
set -eu
probe=/usr/lib/salami/check-ims

for attempt in 1 2 3 4 5; do
    printf 'IMS boot snapshot attempt %s\n' "$attempt"
    if timeout 8 "$probe" --pdp; then
        break
    fi
    if [ "$attempt" = 5 ]; then
        echo 'IMSA did not answer the boot snapshot requests.'
        exit 1
    fi
    sleep 2
done

timeout 70 "$probe" --watch 40 --pdp --block || :
timeout 15 "$probe" --settings
systemctl show --no-pager -p LoadState -p ActiveState -p ConditionResult -p Result 81voltd.service
