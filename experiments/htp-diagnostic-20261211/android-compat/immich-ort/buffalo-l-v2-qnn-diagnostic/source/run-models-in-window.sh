#!/usr/bin/env bash
set -euo pipefail
[[ $# == 2 && $1 == live ]]
payload=$(realpath -e -- "$2")
[[ -d $SALAMI_BUFFALO_RESULTS && $SALAMI_BUFFALO_RESULTS != *,* && $payload != *,* ]]
[[ $(cat /sys/devices/soc0/soc_id) == 519 ]]
[[ -c /dev/fastrpc-cdsp && -c /dev/dma_heap/system ]]
[[ -s $payload/stock-shells/fastrpc_shell_unsigned_3 ]]
image=salami-bionic-qairt:android15-min
name=salami-buffalo-htp-$$

cleanup() {
    local status=$?
    trap - EXIT
    docker rm -f "$name" >/dev/null 2>&1 || :
    exit "$status"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

flags=(--rm --pull=never --platform linux/arm64 --name "$name" --network none --read-only
    --cap-drop ALL --security-opt=no-new-privileges --pids-limit 64
    --device /dev/fastrpc-cdsp:/dev/fastrpc-cdsp:rw
    --device /dev/dma_heap/system:/dev/dma_heap/system:rw
    --mount "type=bind,source=$payload,target=/probe,readonly"
    --mount "type=bind,source=$payload/stock-shells,target=/vendor/dsp/cdsp,readonly"
    -e 'LD_LIBRARY_PATH=/apex/com.android.runtime/lib64/bionic:/system/lib64:/probe/immich/lib:/probe/lib'
    -e 'ORT_QNN_ENABLE_CPU_BACKEND=1' \
    -e 'DSP_LIBRARY_PATH=/probe/hexagon;/probe/stock-shells'
    -e 'ADSP_LIBRARY_PATH=/probe/hexagon;/probe/stock-shells')

source "$(dirname "$(realpath -e -- "$0")")/selection.sh"
status=0
for task in "${tasks[@]}"; do
    result_name=$task
    if [[ $mode == cpu ]]; then
        result_name=cpu-$task
    fi
    out=$SALAMI_BUFFALO_RESULTS/$result_name
    mkdir -- "$out"
    model_status=0
    echo "BUFFALO_MODEL_START $task $variant $config $(date -Iseconds)"
    profile_args=()
    if [[ $profile == off ]]; then
        profile_args=(no-profile)
    fi
    input="/probe/immich/$task.u8"
    case $variant in
        *-nchw) input="/probe/immich/inputs/$task/center-nchw.f32";;
        *-nhwc) input="/probe/immich/inputs/$task/center-nhwc.f32";;
        stem-matmul) input="/probe/immich/inputs/$task/patches.f32";;
    esac
    model=$variant
    if [[ $variant == baseline ]]; then
        model=model
    fi
    timeout --kill-after=10s 150s docker run "${flags[@]}" \
        -e "SALAMI_BUFFALO_CONFIG=$config" -e "SALAMI_BUFFALO_DUMP=$dump" \
        --mount "type=bind,source=$out,target=/results" "$image" \
        /probe/immich/buffalo-ort "$mode" "$task" "/probe/immich/models/$task/$model.onnx" \
        "$input" /results /probe/immich/lib "${profile_args[@]}" \
        >"$out/stdout.log" 2>"$out/stderr.log" || model_status=$?
    printf '%s\n' "$model_status" >"$out/exit-status"
    cat "$out/stdout.log"
    tail -n 50 "$out/stderr.log" >&2
    echo "BUFFALO_MODEL_END $task $(date -Iseconds) EXIT=$model_status"
    if (( model_status != 0 )); then
        docker rm -f "$name" >/dev/null 2>&1 || :
        status=1
    fi
done
exit "$status"
