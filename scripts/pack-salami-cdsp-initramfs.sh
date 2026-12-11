#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
set -euo pipefail

fail() { printf '%s\n' "$1" >&2; exit 1; }
if [[ $# != 3 ]]; then
    printf 'Usage: %s VERIFIED_CDSP_FIRMWARE_TREE BASE_NEWC_CPIO NEW_NEWC_CPIO\n' "$0" >&2
    exit 2
fi

firmware=$(realpath -e -- "$1")
original=$(realpath -e -- "$2")
output=$(realpath -m -s -- "$3")
[[ -f $original ]] || fail 'Expected a base initramfs file.'
[[ ! -e $output && ! -L $output ]] || fail 'The output initramfs already exists.'

umask 077
stage=$(mktemp -d -- "$(dirname -- "$output")/.salami-cdsp-initramfs.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
trap 'exit 1' HUP INT TERM

manifest=$stage/CDSP-SHA256SUMS
expected=11c24f83d6fe2d991f5481ec53c041cd292a66df921eaf4cec9f85b9b96ae672
cp -- "$firmware/CDSP-SHA256SUMS" "$manifest"
printf '%s  %s\n' "$expected" "$manifest" | sha256sum -c --strict --quiet ||
    fail 'The manifest does not match the verified PHB110 COS15 831 payload.'

prefix=lib/firmware
cdsp_dir=$prefix/qcom/sm8550/oneplus/salami
input=$stage/files
while read -r _ file; do
    install -D -m 644 -- "$firmware/$file" "$input/$prefix/$file"
done < "$manifest"
(cd "$input/$prefix"; sha256sum -c --strict --quiet "$manifest")

archive=$stage/combined.cpio
cp -- "$original" "$archive"
[[ $(head -c 6 "$archive") == 070701 ]] || fail 'Expected an uncompressed newc initramfs.'
cpio -it --quiet < "$archive" > "$stage/original.list"
grep -Fxq -e "$cdsp_dir" -e "./$cdsp_dir" "$stage/original.list" ||
    fail 'Expected the Salami firmware directory in the base initramfs.'
if grep -Eq '^(\./)?lib/firmware/qcom/sm8550/oneplus/salami/cdsp[._]' "$stage/original.list"; then
    fail 'The base initramfs already contains CDSP firmware.'
fi

(cd "$input"; awk -v prefix="$prefix/" '{print prefix $2}' "$manifest" |
    cpio --quiet --append -o --format=newc --owner=0:0 -F "$archive")
mkdir "$stage/check"
(
    cd "$stage/check"
    cpio -id --quiet --no-absolute-filenames "$cdsp_dir/cdsp[._]*" < "$archive"
    cd "$prefix"
    sha256sum -c --strict --quiet "$manifest"
)

mv -nT -- "$archive" "$output"
[[ ! -e $archive ]] || fail 'The output initramfs was created concurrently.'
