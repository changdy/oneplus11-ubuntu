#!/bin/bash
set -euo pipefail

pipewire > /run/camera/pipewire.log 2>&1 &
server=$!
wireplumber > /run/camera/wireplumber.log 2>&1 &
manager=$!
trap 'kill "$manager" "$server" 2>/dev/null || :' EXIT

for (( attempt=0; attempt<20; attempt++ )); do
    if timeout 3s pw-dump > /run/camera/graph.json && node=$(python3 - <<'PY'
import json

with open('/run/camera/graph.json') as file:
    objects = json.load(file)
for item in objects:
    props = item.get('info', {}).get('props', {})
    if props.get('media.class') == 'Video/Source' and props.get('device.api') == 'libcamera':
        print(props['object.serial'])
        break
else:
    raise SystemExit(1)
PY
)
    then
        echo 'PipeWire exported a libcamera Video/Source node'
        timeout 60s gst-launch-1.0 -q pipewiresrc target-object="$node" ! \
            video/x-raw,width=640,height=480 ! fakesink num-buffers=3
        echo 'GStreamer obtained 3 buffers through PipeWire'
        exit 0
    fi
    sleep 1
done
cat /run/camera/pipewire.log /run/camera/wireplumber.log
exit 1
