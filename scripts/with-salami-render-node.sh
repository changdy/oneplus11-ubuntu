#!/bin/sh
set -eu

render_node=/dev/dri/by-path/platform-3d00000.gpu-render
if [ -z "${WLR_RENDER_DRM_DEVICE:-}" ] &&
    [ -c "$render_node" ] && [ -r "$render_node" ] && [ -w "$render_node" ]; then
    export WLR_RENDER_DRM_DEVICE="$render_node"
fi
exec "$@"
