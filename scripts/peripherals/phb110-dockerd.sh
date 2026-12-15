#!/bin/sh
# Opt in on this boot only. Preserve administrator configs and link6 rollback.
set -eu
kernel=4c3546952b7600e4aa5916a49f773c1f0d777fe22097da469f132b8b4bb78a44
pair="$kernel 72d1dc9a052787a73ab272818f5d4bd08ec84e8ea037f718a1080a969ce370d8"
legacy=c560676a4430f82fb21f095c8f30a2ddcd8d7b7f96e42ce604c9770c7cdb6442
config=/etc/docker/daemon.json
defaults=/usr/local/lib/salami/docker-defaults.json

if [ -f /run/salami-full/module.sha256 ] && [ -f "$defaults" ] &&
    [ -f "$config" ] && [ ! -L "$config" ] &&
    printf '%s  %s\n' "$legacy" "$config" "$kernel" /sys/kernel/notes | sha256sum -c --status - &&
    printf '%s\0' "$pair" | cmp -s - /sys/firmware/devicetree/base/oneplus,salami-voice-pair &&
    printf '%s\n' "$pair" | cmp -s - /run/salami-usb-voice/active; then
    exec /usr/bin/dockerd "$@" --config-file "$defaults"
fi
exec /usr/bin/dockerd "$@"
