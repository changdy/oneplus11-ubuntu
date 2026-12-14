#!/bin/bash
set -euo pipefail
device=$1
test "$(id -un)" = salami
test -n "$XDG_SESSION_ID"
test "$(loginctl show-session "$XDG_SESSION_ID" --property=Active --value)" = yes
test "$(loginctl show-session "$XDG_SESSION_ID" --property=Seat --value)" = seat0
exec 3<>"$device"
exec 3>&-
printf 'Active salami session opened %s for read/write\n' "$device"

# Keep standard input open until fbcli receives the completion event.
export GSETTINGS_BACKEND=memory
export G_MESSAGES_DEBUG=all
dbus-run-session -- bash -eu -c '
    for invocation in button-pressed/full button-released/quiet button-pressed/silent; do
        event=${invocation%/*}
        profile=${invocation#*/}
        printf "Test event %s in %s mode\n" "$event" "$profile"
        sleep 3 | fbcli --event="$event" --profile="$profile" --timeout=-1 --watch=2
    done
'
