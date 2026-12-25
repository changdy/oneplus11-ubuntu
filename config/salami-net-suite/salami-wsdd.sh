#!/bin/sh
# Run wsdd bound away from cellular interfaces using current hostname.
set -eu
name=$(cat /etc/hostname 2>/dev/null || hostname)
args="--shortlog -n $name -w WORKGROUP"
for path in /sys/class/net/*; do
    iface=${path##*/}
    case "$iface" in
        lo|wwan*|rmnet*|docker*|br-*|veth*) continue ;;
    esac
    args="$args -i $iface"
done
# Fallback to loopback-safe error message if only cellular/lo exist yet
if ! printf '%s' "$args" | grep -q ' -i '; then
    exec /usr/bin/wsdd --shortlog -n "$name" -w WORKGROUP -i lo
fi
# shellcheck disable=SC2086
exec /usr/bin/wsdd $args
