#!/usr/bin/env bash
set -euo pipefail
umask 027
[[ $# == 2 ]]
source_dir=$(dirname "$(realpath -e -- "$0")")
inputs=$(realpath -e -- "$source_dir/../..")
ndk=$(realpath -e -- "$1")
destination=$(realpath -m -- "$2")
original="$inputs/buffalo-l-v2-bionic-probe.tgz"
overlay="$inputs/buffalo-l-v2-qnn-diagnostic/buffalo-l-v2-qnn-diagnostic-overlay.tgz"
printf '%s  %s\n' d10d56ddebc31a5a67ee75bc073d7790f0a6e64bc23dca6ec9b0f3c9cce88e4c "$original" \
    c8e80739292cf94376f005b7a255801adb738556c29268f3355697e832bbb51d "$overlay" | sha256sum -c --strict

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
tar -xzf "$original" -C "$work"
tar -xzf "$overlay" -C "$work"
original="$work/buffalo-l-v2-bionic-probe"
overlay="$work/buffalo-l-v2-qnn-diagnostic-overlay"
(cd "$original" && sha256sum -c --strict --quiet SHA256SUMS)
(cd "$overlay" && sha256sum -c --strict --quiet SHA256SUMS)
mkdir -p -- "$work/payload/models/"{detection,recognition} "$work/payload/lib"
for task in detection recognition; do
    install -m 644 "$overlay/payload/models/$task/full-nchw.onnx" "$work/payload/models/$task/"
    install -m 644 "$original/payload/models/$task/model.safetensors" "$work/payload/models/$task/"
done
for library in libonnxruntime.so libonnxruntime_providers_qnn.so libandroid.so; do
    install -m 644 "$original/payload/lib/$library" "$work/payload/lib/"
done
"$ndk/bin/clang" --target=aarch64-linux-android34 -std=c17 -O2 -Wall -Wextra -Werror \
    -I "$inputs/headers" "$source_dir/buffalo-service.c" \
    -L "$work/payload/lib" -lonnxruntime -o "$work/payload/buffalo-service"
(cd "$work/payload" && find . -type f -print0 | sort -z | xargs -0 sha256sum) >"$work/SHA256SUMS"
mv -- "$work/SHA256SUMS" "$work/payload/"
mkdir -- "$destination"
cp -a -- "$work/payload/." "$destination/"
(cd "$destination" && sha256sum -c --strict SHA256SUMS)
