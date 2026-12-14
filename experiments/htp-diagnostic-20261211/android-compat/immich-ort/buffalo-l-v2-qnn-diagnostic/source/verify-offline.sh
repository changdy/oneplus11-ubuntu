#!/usr/bin/env bash
set -euo pipefail
[[ $# == 4 ]]
overlay=$(realpath -e "$1")
original=$(realpath -e "$2")
base=$(realpath -e "$3")
logs=$(realpath -e "$4")
work=$(mktemp -d)
root="$work/rootfs"
cleanup() {
    local status=$?
    for target in dev/null dev/urandom proc results; do
        if mountpoint -q "$root/$target"; then
            umount "$root/$target" || exit 1
        fi
    done
    rm -rf -- "$work" || status=1
    exit "$status"
}
trap cleanup EXIT
bundle="$work/buffalo-l-v2-qnn-diagnostic-overlay"
(cd "$(dirname "$overlay")" && sha256sum -c --strict "$(basename "$overlay").sha256")
tar -xzf "$overlay" -C "$work"
(cd "$bundle" && sha256sum -c --strict --quiet SHA256SUMS)
bash "$bundle/start-window.sh" "$base" "$original" "$logs/staging-only" --prepare-only
tar -xzf "$base" -C "$work" ./salami-bionic-qairt-android15-min.tar ./payload/lib ./payload/hexagon
tar -xzf "$original" -C "$work"

mkdir "$root"
python3 - "$work/salami-bionic-qairt-android15-min.tar" "$root" <<'PY'
import json
import sys
import tarfile

with tarfile.open(sys.argv[1]) as image:
    manifest, = json.load(image.extractfile("manifest.json"))
    for name in manifest["Layers"]:
        with tarfile.open(fileobj=image.extractfile(name), mode="r|*") as layer:
            layer.extractall(sys.argv[2], filter="fully_trusted")
PY
mv "$work/payload" "$root/probe"
mv "$work/buffalo-l-v2-bionic-probe/payload" "$root/probe/immich"
cp -a "$bundle/payload/models/." "$root/probe/immich/models/"
cp -a "$bundle/payload/inputs" "$bundle/payload/buffalo-ort" "$root/probe/immich/"
install -m 755 "$(command -v qemu-aarch64-static)" "$root/qemu-aarch64-static"
mkdir "$root/results" "$root/proc" "$root/dev"
mount --make-rprivate /
mount --bind "$logs" "$root/results"
mount -t proc proc "$root/proc"
for device in null urandom; do
    touch "$root/dev/$device"
    mount --bind "/dev/$device" "$root/dev/$device"
done
ld=/apex/com.android.runtime/lib64/bionic:/system/lib64:/probe/immich/lib:/probe/lib
run() {
    local mode=$1 task=$2 variant=$3 input=$4 label=$5
    local result_name=$task status=0
    if [[ $mode == cpu ]]; then
        result_name=cpu-$task
    fi
    mkdir -p "$logs/$label/$result_name"
    timeout --kill-after=5s 180s chroot "$root" /qemu-aarch64-static -E "LD_LIBRARY_PATH=$ld" \
        -E DSP_LIBRARY_PATH=/probe/hexagon -E ADSP_LIBRARY_PATH=/probe/hexagon -E ORT_QNN_ENABLE_CPU_BACKEND=1 \
        -E SALAMI_BUFFALO_CONFIG=default /system/bin/linker64 /probe/immich/buffalo-ort "$mode" "$task" \
        "/probe/immich/models/$task/$variant.onnx" "/probe/immich/$input" "/results/$label/$result_name" \
        /probe/immich/lib >"$logs/$label/$result_name/stdout.log" 2>"$logs/$label/$result_name/stderr.log" || status=$?
    printf '%s\n' "$status" >"$logs/$label/$result_name/exit-status"
    return "$status"
}
run cpu recognition cast recognition.u8 cast & cast_pid=$!
run cpu recognition cast-layout recognition.u8 cast-layout & layout_pid=$!
run cpu detection preprocess detection.u8 preprocess & prep_pid=$!
run cpu detection stem-matmul inputs/detection/patches.f32 stem-matmul & matmul_pid=$!
run cpu recognition full-nchw inputs/recognition/center-nchw.f32 full-nchw & full_pid=$!
status=0
run htp recognition stem-nchw inputs/recognition/center-nchw.f32 no-device || status=$?
[[ $status == 1 ]]
test -s "$logs/no-device/recognition/outputs.tsv"
grep -Fq 'HTP mode produced no QNN graph assignment' "$logs/no-device/recognition/stderr.log"
wait "$cast_pid"
wait "$layout_pid"
wait "$prep_pid"
wait "$matmul_pid"
wait "$full_pid"
ref="$root/probe/immich/cpu-reference"
check="$bundle/compare.py"
stages="$bundle/payload/stage-reference"
python3 "$check" stage "$stages/cast" "$logs/cast" --task recognition --cpu
python3 "$check" stage "$stages/cast-layout" "$logs/cast-layout" --task recognition --cpu
python3 "$check" stage "$stages/preprocess" "$logs/preprocess" --task detection --cpu
python3 "$check" stage "$stages/stem-matmul" "$logs/stem-matmul" --task detection --cpu
python3 "$check" cpu "$ref" "$logs/full-nchw" --task recognition
if python3 "$check" stage "$stages/stem-nchw" "$logs/no-device" --task recognition; then
    echo 'Missing-device run passed the hardware gate' >&2
    exit 1
fi
