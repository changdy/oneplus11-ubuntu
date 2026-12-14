#!/bin/sh
set -eu
export LC_ALL=C
runtime=/run/ssc-pulse
evidence=$runtime/evidence.txt
light_client=
led=
torch_owned=0
mkdir "$runtime"
. /fixture/ssc-sampling.sh

record() { printf '%s\n' "$*" >> "$evidence"; }
exec_ssc_cli() {
    printf '%s\n' "$1" >> "$runtime/client-starts"
    exec /bin/busybox timeout -k 1 "$3" /usr/bin/ssccli --sensor="$1" --timeout="$2"
}
finish() {
    status=$?
    trap - EXIT
    torch_off || status=1
    if [ -n "$light_client" ]; then
        kill -TERM "$light_client" 2>/dev/null || :
        wait "$light_client" 2>/dev/null || :
    fi
    exit "$status"
}
trap finish EXIT
trap 'exit 1' HUP INT TERM
measure_acceleration
measure_light
