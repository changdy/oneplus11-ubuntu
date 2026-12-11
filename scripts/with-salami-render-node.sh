#!/bin/sh
set -eu

render_node=/dev/dri/by-path/platform-3d00000.gpu-render
flip_retry=/usr/lib/salami/dsi-flip-retry.so
if [ -z "${WLR_RENDER_DRM_DEVICE:-}" ] &&
    [ -c "$render_node" ] && [ -r "$render_node" ] && [ -w "$render_node" ]; then
    export WLR_RENDER_DRM_DEVICE="$render_node"
fi
if [ -r "$flip_retry" ] && [ -d /sys/bus/platform/devices/ae01000.display-controller ]; then
    export LD_PRELOAD="$flip_retry${LD_PRELOAD:+:$LD_PRELOAD}"
fi
exec "$@"
