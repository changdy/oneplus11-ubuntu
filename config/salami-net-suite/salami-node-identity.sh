#!/bin/sh
# Compute or apply a persistent RFC 1123 hostname without colliding across multiple OnePlus 11 units.
set -eu
id_file=/etc/salami/hostname
mkdir -p /etc/salami

valid_name() {
    printf '%s' "$1" | grep -Eq '^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$'
}

if [ -s "$id_file" ]; then
    name=$(tr -d ' \t\r\n' < "$id_file")
    if ! valid_name "$name"; then
        echo "Invalid persisted hostname in $id_file" >&2
        exit 1
    fi
else
    seed=""
    if [ -s /etc/machine-id ]; then
        seed=$(tr -d ' \t\r\n' < /etc/machine-id)
    elif [ -r /sys/firmware/devicetree/base/serial-number ]; then
        seed=$(tr -d '\0 \t\r\n' < /sys/firmware/devicetree/base/serial-number)
    fi
    if [ -z "$seed" ]; then
        echo "No machine-id or serial-number available for node identity" >&2
        exit 1
    fi
    suffix=$(printf '%s' "$seed" | sha256sum | cut -c1-4)
    name="node-$suffix"
    printf '%s\n' "$name" > "$id_file"
    chmod 0644 "$id_file"
fi

printf '%s\n' "$name" > /etc/hostname
if command -v hostnamectl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
    hostnamectl set-hostname "$name" 2>/dev/null || hostname "$name"
else
    hostname "$name" 2>/dev/null || true
fi

# Maintain 127.0.1.1 entry cleanly for local resolution.
if [ -f /etc/hosts ]; then
    tmp=$(mktemp /etc/.hosts.XXXXXX)
    grep -v '^127\.0\.1\.1[[:space:]]' /etc/hosts > "$tmp" || true
    printf '127.0.1.1\t%s %s.local\n' "$name" "$name" >> "$tmp"
    chmod 0644 "$tmp"
    mv -f "$tmp" /etc/hosts
else
    printf '127.0.0.1\tlocalhost\n127.0.1.1\t%s %s.local\n::1\t\tlocalhost ip6-localhost ip6-loopback\n' "$name" "$name" > /etc/hosts
fi
