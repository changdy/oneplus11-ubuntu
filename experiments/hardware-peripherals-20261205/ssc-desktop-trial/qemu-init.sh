#!/bin/busybox sh
set -eu
export PATH=/bin:/usr/bin:/usr/sbin
export PROTOCOL_BUFFERS_PYTHON_IMPLEMENTATION=python
export PYTHONUNBUFFERED=1

finish() {
    status=$?
    trap - EXIT
    echo "SALAMI_SSC_DESKTOP_FIXTURE_EXIT=$status"
    poweroff -f
    sleep 10
}
trap finish EXIT

mkdir -p /run/dbus /run/udev /tmp
insmod /fixture/fixture-fastrpc.ko
dbus-daemon --config-file=/fixture/dbus.conf --fork
/usr/lib/systemd/systemd-udevd --daemon
udevadm trigger --action=add /sys/devices/virtual/misc/fastrpc-adsp
udevadm settle --timeout=15
python3 /fixture/verify-ssc.py
