#!/usr/bin/env bash
set -euo pipefail
umask 022
export LC_ALL=C

[[ $# == 1 ]] || { echo 'Usage: stage-voice-ims.sh NEW_STAGE_DIRECTORY' >&2; exit 2; }
here=$(cd -- "$(dirname -- "$0")" && pwd)
candidate=$here/../sms-ack-netlink-20261211-042026
sha=0be962743746506d836d9ef8270260c9b5db42ddd435e889393e8cea351a28dc
binary=usr/sbin/ModemManager
(cd "$candidate" && sha256sum --strict -c SHA256SUMS)
printf '%s  %s\n' "$sha" "$candidate/ModemManager" | sha256sum --strict -c -
readelf -hW "$candidate/ModemManager" | grep -Eq 'Machine:[[:blank:]]+AArch64$'

out=$(realpath -m -- "$1")
mkdir -m 0755 -- "$out"
install -D -m 0755 "$candidate/ModemManager" "$out/$binary"
printf '%s  %s\n' "$sha" "$binary" > "$out/voice-ims-overlay.sha256"
(
    cd "$out"
    sha256sum --strict -c voice-ims-overlay.sha256
    tar --format=ustar --mtime=@0 --numeric-owner --owner=0 --group=0 -cpf voice-ims-overlay.tar "$binary"
    sha256sum voice-ims-overlay.tar voice-ims-overlay.sha256 > SHA256SUMS
    sha256sum --strict -c SHA256SUMS
)
