#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
set -eu

fail() { printf '%s\n' "$1" >&2; exit 1; }
identify=
case ${0##*/} in
    salami-nfc-identify)
        if [ "$#" -ne 2 ]; then
            printf 'Usage: %s NFC_DEVICE POLL_SECONDS\n' "$0" >&2
            exit 2
        fi
        identify=1 ;;
    *)
        if [ "$#" -gt 2 ]; then
            printf 'Usage: %s [NFC_DEVICE] [POLL_SECONDS]\n' "$0" >&2
            exit 2
        fi ;;
esac
[ "$(id -u)" = 0 ] || fail 'Run the NFC reader as root.'

controller=${1:-nfc0}
seconds=${2:-20}
case $controller in
    nfc*) number=${controller#nfc} ;;
    *) fail 'Expected an NFC controller name such as nfc0.' ;;
esac
case $number in
    ''|*[!0-9]*) fail 'Expected an NFC controller name such as nfc0.' ;;
esac
case $seconds in
    ''|*[!0-9]*) fail 'Expected a scan window from 1 to 180 seconds.' ;;
esac
[ "$seconds" -ge 1 ] 2>/dev/null && [ "$seconds" -le 180 ] ||
    fail 'Expected a scan window from 1 to 180 seconds.'
[ -e "/sys/class/nfc/$controller" ] || fail "NFC controller $controller is unavailable."

exec 9>"/run/lock/salami-nfc-$controller.lock"
flock -n 9 || fail "NFC controller $controller is already in use by the reader."
tools=/usr/lib/salami/nfc-reader
if [ -n "$identify" ]; then
    exec "$tools/nfc-identify" "$controller" "$seconds"
fi
. "$tools/nfc-read-tag.sh"
nfc_read_tag "$controller" "$seconds" "$tools"
