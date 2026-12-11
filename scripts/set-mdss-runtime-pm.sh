#!/bin/sh
set -eu

case "${1-}" in
    status|on|auto) ;;
    *) echo "Usage: $0 status|on|auto" >&2; exit 2 ;;
esac

mdss=/sys/bus/platform/drivers/msm-mdss/ae00000.display-subsystem
if [ "$(tr -d '\000' </sys/firmware/devicetree/base/model)" != 'OnePlus 11 (salami)' ] ||
   ! tr '\000' '\n' <"$mdss/of_node/compatible" | grep -Fxq 'qcom,sm8550-mdss'; then
    echo 'Expected the Salami SM8550 display subsystem.' >&2
    exit 1
fi

if [ "$1" != status ]; then
    if [ "$1" = on ]; then
        # The controller can suspend between this check and the sysfs write.
        # A synchronous resume on the installed ext4 system has blocked its root I/O.
        if [ ! -s /run/salami-userdata-trial/boot-id ] || [ "$(findmnt -nro FSTYPE /)" != overlay ]; then
            echo 'Manual MDSS holds require the read-only RAM trial.' >&2
            exit 1
        fi
        if [ "$(cat "$mdss/power/runtime_status")" != active ]; then
            echo 'Apply while the display subsystem is active, before the screen goes to sleep.' >&2
            exit 1
        fi
    fi
    printf '%s\n' "$1" >"$mdss/power/control"
    test "$(cat "$mdss/power/control")" = "$1"
fi
for field in control runtime_status runtime_suspended_time; do
    printf '%s %s\n' "$field" "$(cat "$mdss/power/$field")"
done
