#!/usr/bin/env bash
set -euo pipefail
umask 077

fail() { printf '%s\n' "$*" >&2; exit 1; }
[[ $# == 4 && $EUID == 0 ]] || fail 'Expected root, boot ID, modem PID, capture duration and label.'
boot=$1 pid=$2 seconds=$3 label=$4
[[ $boot == "$(cat /proc/sys/kernel/random/boot_id)" ]] || fail 'The phone has rebooted.'
[[ $pid =~ ^[1-9][0-9]*$ && $seconds =~ ^[1-9][0-9]{1,4}$ && $seconds -le 14400 ]] ||
    fail 'Expected a process ID and a capture duration from 10 to 14400 seconds.'
[[ $label =~ ^[a-z][a-z0-9-]+$ ]] || fail 'Invalid capture label.'
tr '\000' '\n' </sys/firmware/devicetree/base/compatible | grep -Fxq oneplus,salami ||
    fail 'The live device tree does not identify a OnePlus Salami.'

kit=$(dirname "$(realpath -e -- "$0")")
[[ $kit == /run/salami-mm-native-watch && $(stat -f -c %T "$kit") == tmpfs ]] ||
    fail 'Expected the staged debugger under /run.'
[[ $(stat -c '%u:%a' "$kit") == 0:700 ]] || fail 'The staged debugger directory must be private.'

exec {lock}>/run/lock/salami-mm-backtrace.lock
flock -n "$lock" || fail 'Another ModemManager debugger attachment is active.'
systemctl is-active --quiet ModemManager.service || fail 'ModemManager is inactive.'
[[ $(systemctl show -p MainPID --value ModemManager.service) == "$pid" ]] ||
    fail 'ModemManager restarted before attachment.'
[[ $(sha256sum < "/proc/$pid/exe") == 'ce1c22f8225d22c1305d02aea93e157c212dcc8b91c03aad59d7e0b22739625b  -' ]] ||
    fail 'The running ModemManager differs from the symbol-matched package.'
grep -Eq '^TracerPid:[[:space:]]+0$' "/proc/$pid/status" ||
    fail 'Another debugger is already attached to the process.'
[[ ! -e $kit/$label.log && ! -e $kit/$label.result ]] || fail 'The capture label already exists.'

printf 'boot=%s pid=%s duration=%s started=%s\n' "$boot" "$pid" "$seconds" "$(date --iso-8601=seconds)" > "$kit/$label.log"
export LD_LIBRARY_PATH="$kit/usr/lib/aarch64-linux-gnu"
export DEBUGINFOD_URLS= PYTHONNOUSERSITE=1
status=0
timeout --foreground --signal=INT --kill-after=20 "$seconds" "$kit/usr/bin/gdb" \
    --data-directory="$kit/usr/share/gdb" -q -nx --batch \
    -iex 'set auto-load off' -iex 'set debuginfod enabled off' \
    -iex "set debug-file-directory $kit/debug" -iex 'set print frame-arguments none' \
    -ex "file /usr/sbin/ModemManager" -ex "attach $pid" -x "$kit/capture-mm-backtrace.py" \
    >> "$kit/$label.log" 2>&1 || status=$?
status_file=$kit/$label.status.tmp
{
    printf 'capture_status=%s\nfinished=%s\n' "$status" "$(date --iso-8601=seconds)"
    systemctl show -p ActiveState -p MainPID -p NRestarts ModemManager.service
    if [[ -r /proc/$pid/status ]]; then grep '^TracerPid:' "/proc/$pid/status"; fi
} > "$status_file"
mv -- "$status_file" "$kit/$label.result"
if (( status != 0 && status != 124 )); then exit "$status"; fi
