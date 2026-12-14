#!/usr/bin/env bash
set -euo pipefail

[[ $# == 2 && ( $1 == offline || $1 == live ) ]]
mode=$1
payload=$(realpath -e -- "$2")
image=salami-bionic-qairt:android15-min
name=salami-htp-bionic-$$
work=$(dirname -- "$payload")
trace_pid=
flags=(--rm --pull=never --platform linux/arm64 --name "$name" --network none --read-only
    --cap-drop ALL --security-opt=no-new-privileges
    --mount "type=bind,source=$payload,target=/probe,readonly"
    -e 'DSP_LIBRARY_PATH=/probe/hexagon;/probe/stock-shells'
    -e 'ADSP_LIBRARY_PATH=/probe/hexagon;/probe/stock-shells')
cleanup() {
    local status=$?
    trap - EXIT
    docker rm -f "$name" >/dev/null 2>&1 || :
    if [[ -n $trace_pid ]]; then
        kill -INT "$trace_pid" 2>/dev/null || :
        wait "$trace_pid" 2>/dev/null || :
    fi
    if [[ -s $work/qnn-client-stdout.log ]]; then
        cat "$work/qnn-client-stdout.log"
    fi
    if [[ -s $work/qnn-client-stderr.log ]]; then
        cat "$work/qnn-client-stderr.log" >&2
    fi
    if [[ -s $work/qnn-client-syscalls.log ]]; then
        grep -Eai 'libQnnHtpV73Skel|libc\+\+(abi)?\.so\.1|fastrpc_shell|/dev/fastrpc-cdsp|/dev/dma_heap' \
            "$work/qnn-client-syscalls.log" | tail -110 || :
    fi
    exit "$status"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

run() { timeout --kill-after=5s 25s docker run "${flags[@]}" "$image" "$@"; }

trace_client() {
    local launcher init_pid host_pid= tracer= attempt status=0
    timeout --kill-after=5s 30s docker run "${flags[@]}" --init --entrypoint /probe/bin/busybox \
        "$image" sh -c 'kill -STOP "$$"; exec /system/bin/linker64 "$@"' qnn-client "$@" \
        > "$work/qnn-client-stdout.log" 2> "$work/qnn-client-stderr.log" &
    launcher=$!
    for attempt in {1..65}; do
        init_pid=$(docker inspect --format '{{.State.Pid}}' "$name" 2>/dev/null || :)
        if [[ $init_pid =~ ^[1-9][0-9]*$ ]]; then
            host_pid=$(docker top "$name" -eo pid,ppid,stat 2>/dev/null |
                awk -v parent="$init_pid" '$2 == parent && $3 ~ /^T/ { print $1 }' || :)
            [[ $host_pid =~ ^[1-9][0-9]*$ ]] && break
        fi
        kill -0 "$launcher" 2>/dev/null || break
        sleep 0.1
    done
    [[ $host_pid =~ ^[1-9][0-9]*$ ]] || {
        echo 'The QNN client did not reach the trace barrier' >&2
        return 1
    }
    "$work/strace" -f -yy -s 200 -e trace=openat,openat2,ioctl \
        -o "$work/qnn-client-syscalls.log" -p "$host_pid" &
    trace_pid=$!
    for attempt in {1..25}; do
        tracer=$(awk '$1 == "TracerPid:" { print $2 }' "/proc/$host_pid/status" 2>/dev/null || :)
        [[ $tracer == "$trace_pid" ]] && break
        kill -0 "$trace_pid" 2>/dev/null || break
        sleep 0.1
    done
    [[ $tracer == "$trace_pid" ]] || {
        echo 'The tracer could not attach to the isolated QNN client' >&2
        return 1
    }
    echo 'SALAMI_QNN_CLIENT_TRACE_ATTACHED'
    kill -CONT "$host_pid"
    wait "$launcher" || status=$?
    return "$status"
}

if [[ $mode == offline ]]; then
    run /probe/bin/qnn-net-run --version
    run /probe/bin/check-android-qnn-libs
    run /probe/bin/check-fastrpc-abi
    exit
fi

[[ $(cat /sys/devices/soc0/soc_id) == 519 ]]
[[ -c /dev/fastrpc-cdsp && -c /dev/dma_heap/system ]]
[[ -s $payload/stock-shells/fastrpc_shell_unsigned_3 ]]
flags+=(--device /dev/fastrpc-cdsp:/dev/fastrpc-cdsp:rw
    --device /dev/dma_heap/system:/dev/dma_heap/system:rw
    --mount "type=bind,source=$payload/stock-shells,target=/vendor/dsp/cdsp,readonly")
run /probe/bin/check-android-qnn-libs
if [[ -x $payload/bin/busybox && -x $work/strace ]]; then
    trace_client /probe/bin/probe-salami-htp /probe/lib/libQnnHtp.so htp
    exit
fi
if ! run /probe/bin/probe-salami-htp /probe/lib/libQnnHtp.so htp; then
    run /probe/bin/probe-salami-htp /probe/lib/libQnnHtp.so htp --no-log
fi
