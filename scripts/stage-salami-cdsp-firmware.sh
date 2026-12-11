#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
set -euo pipefail

if [[ $# != 2 ]]; then
    printf 'Usage: %s PHB110-COS15-831-modem.img NEW_FIRMWARE_TREE\n' "$0" >&2
    exit 2
fi

image=$(realpath -e -- "$1")
output=$(realpath -m -s -- "$2")
expected=ae9c2fef1df72e46a3a9ead3eda34ee9d1a7333787bfa21f829b4c13bbc21bb1
[[ -f $image ]] || { printf 'Expected a regular modem.img file.\n' >&2; exit 2; }
actual=$(sha256sum < "$image")
if [[ ${actual%% *} != "$expected" ]]; then
    printf 'The modem image does not match the verified PHB110 COS15 831 OTA.\n' >&2
    exit 2
fi
if [[ -e $output || -L $output ]]; then
    printf 'The staging destination already exists: %s\n' "$output" >&2
    exit 2
fi

umask 077
stage=$(mktemp -d -- "$(dirname -- "$output")/.salami-cdsp.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
trap 'exit 1' HUP INT TERM

firmware_path=qcom/sm8550/oneplus/salami
files=(cdsp.mdt cdsp.b{00..13} cdsp.b15 cdsp_dtb.mdt cdsp_dtb.b{00..02})
mkdir -p -- "$stage/$firmware_path"
sources=("${files[@]/#/::\/image\/}")
mcopy -i "$image" "${sources[@]}" "$stage/$firmware_path/"

(
    cd "$stage"
    for file in "${files[@]}"; do
        test -s "$firmware_path/$file"
    done
    sha256sum -- "${files[@]/#/$firmware_path/}" > CDSP-SHA256SUMS
    printf 'stock-build=PHB110_15.0.0.831(CN01)\nmodem-image-sha256=%s\n' "$expected" > CDSP-SOURCE.txt
)

# Publish only the complete tree; a racing caller must keep its own output.
mv -nT -- "$stage" "$output"
if [[ -d $stage ]]; then
    printf 'The staging destination was created concurrently: %s\n' "$output" >&2
    exit 2
fi
trap - EXIT HUP INT TERM
