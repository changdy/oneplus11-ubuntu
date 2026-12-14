#!/usr/bin/env bash
set -euo pipefail
[[ $# == 5 && $EUID == 0 ]]
source_dir=$(dirname "$(realpath -e -- "$0")")
inputs=$(realpath -e -- "$source_dir/../../../..")
immich=$(realpath -e -- "$1")
python=$(realpath -s -e -- "$2")
rootfs=$(realpath -e -- "$3")
payload=$(realpath -e -- "$4")
output=$(realpath -m -- "$5")
mkdir -- "$output"
mkdir "$output/cache"
cp -a -- "$inputs/immich-fixture/cache/." "$output/cache/"
(cd "$payload" && sha256sum -c --strict --quiet SHA256SUMS)

work=$(mktemp -d /tmp/buffalo-ipc.XXXXXX)
pid=
cleanup() {
    if [[ -n $pid ]]; then
        kill -TERM "$pid" 2>/dev/null || :
        for attempt in {1..50}; do
            kill -0 "$pid" 2>/dev/null || break
            sleep 0.2
        done
        kill -KILL "$pid" 2>/dev/null || :
        wait "$pid" || :
    fi
    for target in dev/null dev/urandom proc; do
        if mountpoint -q "$work/$target"; then
            umount "$work/$target" || exit 1
        fi
    done
    rm -rf -- "$work"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
cp -a "$rootfs/apex" "$rootfs/system" "$work/"
cp -a "$payload" "$work/service"
install -m 755 "$(command -v qemu-aarch64-static)" "$work/qemu"
mkdir "$work/ipc" "$work/profiles" "$work/proc" "$work/dev"
mount -t proc proc "$work/proc"
for device in null urandom; do
    touch "$work/dev/$device"
    mount --bind "/dev/$device" "$work/dev/$device"
done
env LD_LIBRARY_PATH=/apex/com.android.runtime/lib64/bionic:/system/lib64:/service/lib \
    chroot "$work" /qemu /system/bin/linker64 /service/buffalo-service cpu /ipc/face.sock /service/models /profiles \
    >"$output/service.log" 2>&1 &
pid=$!
for attempt in {1..120}; do
    [[ ! -S $work/ipc/face.sock ]] || break
    if ! kill -0 "$pid" 2>/dev/null; then
        cat "$output/service.log"
        exit 1
    fi
    sleep 0.25
done
[[ -S $work/ipc/face.sock ]]
export MACHINE_LEARNING_CACHE_FOLDER="$output/cache"
export MACHINE_LEARNING_TEST_PROVIDER=CPUExecutionProvider
export HF_HUB_OFFLINE=1
export PYTHONPATH="$immich/machine-learning${PYTHONPATH:+:$PYTHONPATH}"
cd "$immich/machine-learning"
"$python" "$source_dir/verify-predict.py" "$work/ipc/face.sock" "$inputs/immich-fixture/portrait.jpg" \
    "$inputs/immich-fixture/results/cpu.json" "$output" --timeout 240 2>&1 | tee "$output/predict.log"
kill -TERM "$pid"
wait "$pid"
pid=
mv -- "$work/profiles" "$output/profiles"
for model in detection recognition; do
    [[ $(grep -c "^inference"$'\t'"$model"$'\t'".*delivered=1$" "$output/service.log") == 3 ]]
done
