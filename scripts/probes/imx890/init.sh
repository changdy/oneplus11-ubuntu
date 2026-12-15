#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# QEMU only. The only input device is a read-only virtio test archive.
set -eu
trap '/bin/busybox poweroff -fn' EXIT
export PATH=/bin
/bin/busybox --install -s /bin
mount -t proc proc /proc
mount -t sysfs sysfs /sys
mount -t devtmpfs devtmpfs /dev
tr '\000' '\n' < /proc/device-tree/compatible | grep -Fxq linux,dummy-virt
cd /run
for n in 1 2 3 4 5; do [ ! -b /dev/vda ] || break; sleep 1; done
test "$(cat /sys/block/vda/ro)" = 1
tar -xf /dev/vda
exec /bin/sh guest.sh
