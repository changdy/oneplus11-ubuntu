#!/bin/bash
set -euo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C HOME=/root
stage=prepare

finish() {
    local status=$?
    trap - EXIT
    if [[ $status == 0 ]]; then
        echo SALAMI_CAMERA_QEMU_PASS
    else
        echo "SALAMI_CAMERA_QEMU_FAIL stage=$stage status=$status"
    fi
    /fixture/busybox poweroff -f
    sleep 30
}
trap finish EXIT

test -d /proc/1 || mount -t proc proc /proc
test -d /sys/bus || mount -t sysfs sysfs /sys
test -c /dev/null || mount -t devtmpfs devtmpfs /dev
mkdir -p /run/camera /run/udev
/usr/lib/systemd/systemd-udevd --daemon

stage=dma-heap
modprobe system_heap
udevadm trigger --action=add --subsystem-match=dma_heap
udevadm settle --timeout=15
udevadm info --query=property --name=/dev/dma_heap/system | grep -E '^TAGS=.*:uaccess:'
python3 - <<'PY'
import fcntl
import mmap
import os
import struct

with open('/dev/dma_heap/system', 'r+b', buffering=0) as heap:
    request = struct.pack('=QIIQ', 4096, 0, os.O_RDWR | os.O_CLOEXEC, 0)
    response = fcntl.ioctl(heap, 0xC0184800, request)
    _, fd, _, _ = struct.unpack('=QIIQ', response)
    try:
        with mmap.mmap(fd, 4096) as frame:
            frame[:4] = b'VIMC'
            assert frame[:4] == b'VIMC'
    finally:
        os.close(fd)
print('DMA system heap allocated and mapped a 4096-byte buffer')
PY

stage=kernel-vimc
modprobe vimc
udevadm trigger --action=add --subsystem-match=media --subsystem-match=video4linux
udevadm settle --timeout=15
test -c /dev/media0

stage=libcamera-list
cam --list | tee /run/camera/cameras.txt
grep -iq 'vimc' /run/camera/cameras.txt

stage=libcamera-capture
timeout 30s cam --camera=1 --capture=3 --file='/run/camera/frame-#.bin'
python3 - <<'PY'
from pathlib import Path

frames = sorted(Path('/run/camera').glob('frame-*.bin'))
assert len(frames) == 3, frames
for frame in frames:
    data = frame.read_bytes()
    assert len(data) >= 100_000 and len(set(data)) > 2, (frame, len(data))
print(f'cam obtained 3 nonempty frames, {len(data)} bytes per frame')
PY

stage=gstreamer
timeout 80s gst-launch-1.0 -q libcamerasrc ! video/x-raw,width=640,height=480 ! fakesink num-buffers=3
echo 'GStreamer obtained 3 libcamera buffers'

stage=pipewire
mkdir -m 700 /run/camera/pw
export XDG_RUNTIME_DIR=/run/camera/pw
dbus-run-session -- /fixture/pipewire.sh
