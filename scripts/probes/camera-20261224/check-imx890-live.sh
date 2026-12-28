#!/usr/bin/env bash
set -u
echo "=== TIME $(date -Iseconds) ==="
echo "=== DMESG FOR IMX890 TIMEOUT ==="
dmesg | grep -iE 'imx890|imx581|cci|camss|vcm|smmu|err|fail|timeout' | tail -n 35
echo "=== RETRY IMX890 STANDALONE ==="
sleep 1
LIBCAMERA_LOG_LEVELS=*:WARN timeout 20 cam -c 4 --capture=5 2>&1 || echo "CAM_CAP_RC(4)=$?"
echo "=== DMESG AFTER IMX890 RETRY ==="
dmesg | grep -iE 'imx890|cci|camss|vcm|smmu|err|fail|timeout' | tail -n 25
echo "=== CHECK GST WITH CPU SOFTISP ==="
LIBCAMERA_SOFTISP_MODE=cpu timeout 15 gst-launch-1.0 libcamerasrc ! video/x-raw,width=640,height=480 ! fakesink num-buffers=5 2>&1 || true
echo "=== CHECK SNAPSHOT BINARY & DESKTOP ==="
which snapshot gnome-snapshot 2>&1 || true
ls /usr/share/applications/*snapshot* /usr/share/applications/*camera* 2>&1 || true
echo "=== DONE $(date -Iseconds) ==="
