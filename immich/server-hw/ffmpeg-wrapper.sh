#!/bin/sh
set -eu
export VK_ICD_FILENAMES="${VK_ICD_FILENAMES:-/opt/salami-media/freedreno_icd.json}"
export VK_DRIVER_FILES="${VK_DRIVER_FILES:-/opt/salami-media/freedreno_icd.json}"
export MESA_SHADER_CACHE_DIR="${MESA_SHADER_CACHE_DIR:-/tmp/mesa-shader-cache}"
export XDG_CACHE_HOME="${XDG_CACHE_HOME:-/tmp/mesa-shader-cache}"
mkdir -p "$MESA_SHADER_CACHE_DIR" 2>/dev/null || true
if [ -n "${SALAMI_LIBPLACEBO_CACHE:-}" ]; then
  mkdir -p "$SALAMI_LIBPLACEBO_CACHE" 2>/dev/null || true
fi
exec /opt/salami-media/lib/ld-linux-aarch64.so.1 \
  --library-path /opt/salami-media/lib:/opt/salami-media/lib/aarch64-linux-gnu \
  /opt/salami-media/bin/ffmpeg "$@"
