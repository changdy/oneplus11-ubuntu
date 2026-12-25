#!/bin/sh
# Refresh active user WirePlumber sessions after camera kernel modules finish loading,
# avoiding the cold-boot race where greetd/WirePlumber starts before /dev/media0 exists.
set -eu

for runtime in /run/user/*; do
    [ -d "$runtime" ] || continue
    uid=${runtime##*/}
    case "$uid" in
        ''|*[!0-9]*) continue ;;
    esac
    user=$(id -nu "$uid" 2>/dev/null || continue)
    [ -S "$runtime/bus" ] || continue

    if ! runuser -u "$user" -- env \
        XDG_RUNTIME_DIR="$runtime" \
        DBUS_SESSION_BUS_ADDRESS="unix:path=$runtime/bus" \
        systemctl --user is-active --quiet wireplumber.service 2>/dev/null; then
        continue
    fi

    if runuser -u "$user" -- env \
        XDG_RUNTIME_DIR="$runtime" \
        DBUS_SESSION_BUS_ADDRESS="unix:path=$runtime/bus" \
        wpctl status 2>/dev/null | grep -q '\[libcamera\]'; then
        continue
    fi

    echo "Refreshing WirePlumber for $user ($uid) to detect libcamera devices"
    runuser -u "$user" -- env \
        XDG_RUNTIME_DIR="$runtime" \
        DBUS_SESSION_BUS_ADDRESS="unix:path=$runtime/bus" \
        systemctl --user restart wireplumber.service 2>/dev/null || true
done
exit 0
