#!/bin/sh
set -eu
exec /opt/salami-media/lib/ld-linux-aarch64.so.1 \
  --library-path /opt/salami-media/lib:/opt/salami-media/lib/aarch64-linux-gnu \
  /opt/salami-media/bin/ffprobe "$@"
