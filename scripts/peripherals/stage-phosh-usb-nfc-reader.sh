#!/usr/bin/env bash
set -euo pipefail
repo=$1 input=$2 root=$3 scratch=$4
bundle=nfc-runtime-shared-bundle
unpacked=$scratch/nfc-reader
target=$root/usr/lib/salami/nfc-reader
commands=$root/usr/local/bin

(cd "$input"; sha256sum -c --strict "$bundle.sha256")
mkdir "$unpacked"
tar -xzf "$input/$bundle.tar.gz" -C "$unpacked" ./ndef ./SHA256SUMS
(
    cd "$unpacked"
    awk '$2 ~ /^\.\/ndef\//' SHA256SUMS | sha256sum -c --strict --quiet
)
install -d -m 755 "$target"
cp -a "$unpacked/ndef/." "$target/"
install -m 755 "$commands/salami-nfc-identify" "$target/nfc-identify"
install -m 644 "$repo/scripts/initramfs/nfc-read-tag.sh" "$target/"
install -m 755 "$repo/scripts/salami-nfc-read-tag.sh" "$commands/salami-nfc-read-tag"
ln -sfn salami-nfc-read-tag "$commands/salami-nfc-identify"
