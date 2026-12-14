#!/bin/bash
set -euo pipefail
if [[ ${1:-} == allocate ]]; then
    test "$(id -un)" = salami
    test "$(loginctl show-session auto -p Active --value)" = yes
    test "$(loginctl show-session auto -p Seat --value)" = seat0
    python3 - <<'PY'
import fcntl
import os
import struct

with open('/dev/dma_heap/system', 'r+b', buffering=0) as heap:
    request = struct.pack('=QIIQ', 4096, 0, os.O_CLOEXEC | os.O_RDWR, 0)
    response = fcntl.ioctl(heap, 0xC0184800, request)
    _, fd, _, _ = struct.unpack('=QIIQ', response)
    os.close(fd)
print('Active seat0 user allocated a DMA system heap buffer')
PY
    exit 0
fi

stage=module-autoload
finish() {
    local status=$?
    trap - EXIT
    if [[ $status == 0 ]]; then
        echo SALAMI_CAMERA_SEAT_QEMU_PASS
    else
        echo "SALAMI_CAMERA_SEAT_QEMU_FAIL stage=$stage status=$status"
    fi
    systemctl --no-block poweroff
}
trap finish EXIT

test -d /sys/module/system_heap
test -c /dev/dma_heap/system
stage=udev
udevadm trigger --action=add --subsystem-match=dma_heap
udevadm settle --timeout=15
udevadm info --query=property --name=/dev/dma_heap/system | grep -E '^TAGS=.*:uaccess:'
stage=nonactive-user
if setpriv --reuid=65534 --regid=65534 --clear-groups test -w /dev/dma_heap/system; then
    echo 'DMA system heap unexpectedly writable outside the seat session'
    exit 1
fi
stage=active-login
systemd-run --unit=salami-camera-login --wait --collect --uid=salami \
    -p PAMName=login -p TTYPath=/dev/tty1 -p StandardInput=tty \
    -p StandardOutput=journal+console -p StandardError=journal+console \
    /fixture/camera-seat.sh allocate
