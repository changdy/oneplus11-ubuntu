#!/usr/bin/env bash
set -euo pipefail
[[ $# == 2 && $1 == live ]]
payload=$(realpath -e -- "$2")
results=$SALAMI_IMMICH_RESULTS
service=$SALAMI_IMMICH_BIONIC
[[ -c /dev/fastrpc-cdsp && -c /dev/dma_heap/system ]]
[[ -s $payload/stock-shells/fastrpc_shell_unsigned_3 ]]
gid=${SALAMI_IMMICH_SOCKET_GID:-0}
[[ $gid =~ ^[0-9]+$ ]]
name=salami-buffalo-service-$$
if docker inspect "$name" >/dev/null 2>&1; then
    exit 1
fi

cleanup() {
    local code=$?
    trap - EXIT
    if docker inspect "$name" >/dev/null 2>&1; then
        docker stop -t 10 "$name" >/dev/null || code=1
        docker logs "$name" >"$results/service.log" 2>&1 || code=1
        [[ $(docker inspect -f '{{.State.ExitCode}}' "$name") == 0 ]] || code=1
        docker rm "$name" >/dev/null || code=1
    fi
    exit "$code"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

chmod 0710 "$results"
chgrp "$gid" "$results"
install -d -m 2750 -g "$gid" "$results/ipc"
mkdir -m 700 "$results/profiles"
docker run -d --pull=never --platform linux/arm64 --name "$name" --network none --read-only \
    --user "0:$gid" --cap-drop ALL --security-opt no-new-privileges --pids-limit 64 \
    --device /dev/fastrpc-cdsp:/dev/fastrpc-cdsp:rw --device /dev/dma_heap/system:/dev/dma_heap/system:rw \
    --mount "type=bind,source=$service,target=/service,readonly" \
    --mount "type=bind,source=$payload,target=/probe,readonly" \
    --mount "type=bind,source=$payload/stock-shells,target=/vendor/dsp/cdsp,readonly" \
    --mount "type=bind,source=$results/ipc,target=/ipc" \
    --mount "type=bind,source=$results/profiles,target=/profiles" \
    -e 'LD_LIBRARY_PATH=/apex/com.android.runtime/lib64/bionic:/system/lib64:/service/lib:/probe/lib' \
    -e 'ORT_QNN_ENABLE_CPU_BACKEND=1' \
    -e 'DSP_LIBRARY_PATH=/probe/hexagon;/probe/stock-shells' \
    -e 'ADSP_LIBRARY_PATH=/probe/hexagon;/probe/stock-shells' \
    salami-bionic-qairt:android15-min /service/buffalo-service htp /ipc/face.sock /service/models \
    /service/lib /probe/lib/libQnnHtp.so /profiles

for attempt in {1..180}; do
    [[ ! -S "$results/ipc/face.sock" ]] || break
    [[ $(docker inspect -f '{{.State.Running}}' "$name") == true ]]
    sleep 0.5
done
[[ -S "$results/ipc/face.sock" ]]
timeout --kill-after=10s 90s bash "$SALAMI_IMMICH_CLIENT_HOOK" "$results/ipc" "$results"
