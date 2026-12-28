#!/usr/bin/env bash
dmesg | grep -B 4 -A 8 'video_start_streaming' | head -n 60
echo "=== SNAPSHOT DESKTOP ==="
dpkg -L gnome-snapshot | grep -E 'desktop|bin/'
echo "=== IMX890 DTB/MEDIA ==="
media-ctl -d /dev/media0 -p 2>/dev/null | grep -E 'entity|imx890|csiphy2' | head -n 20 || true
echo "=== DMABUF HEAP UDEV ==="
udevadm info -a /dev/dma_heap/default_cma_region | head -n 15
