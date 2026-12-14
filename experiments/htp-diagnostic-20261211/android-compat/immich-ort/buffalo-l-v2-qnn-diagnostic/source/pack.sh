#!/usr/bin/env bash
set -euo pipefail
umask 077
[[ $# == 5 ]]
source_dir=$(dirname "$(realpath -e -- "$0")")
ndk=$(realpath -e -- "$1")
python=$(realpath -s -e -- "$2")
original=$(realpath -e -- "$3")
live=$(realpath -e -- "$4")
dest=$(realpath -e -- "$5")
reference_source=$(realpath -e "$source_dir/../../buffalo-l-v2-acceptance-inputs")
name=buffalo-l-v2-qnn-diagnostic-overlay
[[ ! -e $dest/$name.tgz && ! -e $dest/$name.tgz.sha256 && ! -e $dest/offline-audit.log ]]
printf '%s  %s\n' d10d56ddebc31a5a67ee75bc073d7790f0a6e64bc23dca6ec9b0f3c9cce88e4c "$original" |
    sha256sum -c --strict

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
tar -xzf "$original" -C "$work"
legacy="$work/buffalo-l-v2-bionic-probe"
(cd "$legacy" && sha256sum -c --strict --quiet SHA256SUMS)
mkdir -p "$work/$name/payload" "$work/native"
cd "$work/$name"
"$python" -u "$source_dir/make-variants.py" "$legacy/payload" "$live" payload | tee "$work/offline-audit.log"
"$ndk/bin/clang" --version
"$ndk/bin/clang" --target=aarch64-linux-android34 -std=c17 -O2 -Wall -Wextra -Werror \
    -I "$source_dir/../../headers" "$source_dir/buffalo-ort.c" -L "$legacy/payload/lib" -lonnxruntime \
    -o payload/buffalo-ort
install -m 644 "$source_dir/compare.py" "$reference_source/prepare.py" "$source_dir/selection.sh" .
install -m 755 "$source_dir/start-window.sh" "$source_dir/run-models-in-window.sh" .
bash -n start-window.sh
bash -n run-models-in-window.sh
bash -n selection.sh
find . -type f -print0 | sort -z | xargs -0 sha256sum > "$work/SHA256SUMS"
mv "$work/SHA256SUMS" .
sha256sum -c --strict --quiet SHA256SUMS
tar --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner -C "$work" -cf - "$name" | gzip -n -1 > "$work/$name.tgz"
cp -- "$work/$name.tgz" "$work/offline-audit.log" "$dest/"
cd "$dest"
sha256sum "$name.tgz" > "$name.tgz.sha256"
sha256sum -c --strict "$name.tgz.sha256"
