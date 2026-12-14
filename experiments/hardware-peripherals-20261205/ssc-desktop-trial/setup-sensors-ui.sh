#!/bin/bash
set -euo pipefail

data=/usr/lib/python3/dist-packages/ssc_server/data
chown salami "$data"
runuser -u salami -- python3 /fixture/verify-phosh-sensors.py --initial-samples
systemctl start salami-ssc-mock.service
for attempt in {1..40}; do
    if journalctl -b -u salami-ssc-mock.service --no-pager | grep -F 'Starting QRTR server (service 400)'; then
        break
    fi
    sleep 0.25
done
journalctl -b -u salami-ssc-mock.service --no-pager | grep -F 'Starting QRTR server (service 400)'
modprobe backlight
insmod /fixture/fixture-backlight.ko
test "$(cat /sys/class/backlight/salami-fixture/actual_brightness)" -eq 60
if [ -f /fixture/ssc-udev-autostart ] && systemctl is-active --quiet iio-sensor-proxy.service; then
    echo 'SSC proxy already active before the FastRPC event'
    exit 1
fi
insmod /fixture/fixture-fastrpc.ko
udevadm settle --timeout=12
tags=$(udevadm info --query=property /sys/devices/virtual/misc/fastrpc-adsp)
grep -E '^IIO_SENSOR_PROXY_TYPE=.*ssc-light' <<< "$tags"
grep -E '^IIO_SENSOR_PROXY_TYPE=.*ssc-accel' <<< "$tags"
if [ -f /fixture/ssc-udev-autostart ]; then
    grep -E '^SYSTEMD_WANTS=.*iio-sensor-proxy\.service' <<< "$tags"
    exit 0
fi
systemctl start iio-sensor-proxy.service
systemctl is-active iio-sensor-proxy.service
for property in HasAmbientLight HasAccelerometer; do
    busctl get-property net.hadess.SensorProxy /net/hadess/SensorProxy net.hadess.SensorProxy "$property" | grep -Fx 'b true'
done
