#!/usr/bin/env bash
set -euo pipefail
[[ $# == 2 ]]
source_dir=$(dirname "$(realpath -e -- "$0")")
fixture=$(realpath -e -- "$SALAMI_IMMICH_FIXTURE")
ipc=$(realpath -e -- "$1")
results=$(realpath -e -- "$2")
[[ $fixture != *,* && $source_dir != *,* ]]
name=salami-buffalo-ml-$$
if docker inspect "$name" >/dev/null 2>&1; then
    exit 1
fi
trap 'docker rm -f "$name" >/dev/null 2>&1 || :' EXIT
trap 'exit 1' HUP INT TERM
docker run --rm --init --name "$name" --pull=never --platform linux/arm64 --network none --read-only \
    --tmpfs /tmp --user 0:0 --cap-drop ALL --security-opt no-new-privileges \
    --mount "type=bind,source=$fixture,target=/fixture,readonly" \
    --mount "type=bind,source=$ipc,target=/ipc,readonly" \
    --mount "type=bind,source=$results,target=/result" \
    --mount "type=bind,source=$source_dir/verify-predict.py,target=/verify-predict.py,readonly" \
    -e HF_HUB_OFFLINE=1 -e MACHINE_LEARNING_CACHE_FOLDER=/fixture/cache \
    -e MACHINE_LEARNING_BIONIC_HTP_SOCKET=/ipc/face.sock \
    --entrypoint python "$SALAMI_IMMICH_TEST_IMAGE" /verify-predict.py \
    /ipc/face.sock /fixture/portrait.jpg /fixture/results/cpu.json /result/htp.json --hardware
