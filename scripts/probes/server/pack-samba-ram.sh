#!/usr/bin/env bash
# Prepare the same Samba files for the isolated live check and RAM overlay.
set -euo pipefail
umask 077
[[ $# == 2 ]] || { echo "Usage: $0 PHOSH_SERVER_BUILD NEW_OUTPUT" >&2; exit 2; }
repo=$(cd "$(dirname "$0")/../../.." && pwd)
art=$(realpath -e "$1/artifacts")
out=$(realpath -m "$2")
[[ ! -e $out && -s $art/server-packages.tsv ]]
(cd "$art"; sha256sum --strict --quiet -c SHA256SUMS)
mkdir -m700 "$out"
work=$(mktemp -d "$out/tmp.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
tar -xJf "$art/rootfs.tar.xz" -C "$work" --wildcards -T "$repo/config/phosh-server/samba-ram.files"
cmp "$work/etc/samba/smb.conf" "$repo/config/phosh-server/smb.conf"
tar -C "$work" --numeric-owner --owner=0 --group=0 --mode='a+rX,go-w' --sort=name --mtime=@0 \
    -czf "$out/server-smb-test.tar.gz" usr etc
(cd "$out"; sha256sum server-smb-test.tar.gz > SHA256SUMS; cat SHA256SUMS)
