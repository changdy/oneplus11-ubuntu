#!/usr/bin/env bash
set -u
echo "=== MOUNTS & RO ==="
grep -E ' (overlay|/run/salami-server-trial/lower) ' /proc/mounts || true
for d in /sys/block/sd*/ro; do echo "$d=$(cat "$d")"; done | head -n 10
cat /run/salami-server-trial/boot-id 2>/dev/null || echo "NO_BOOT_ID"
echo "=== MODULES ==="
lsmod | grep -E 'cci|imx890|phb110|camss|system_heap|cma_heap' || true
echo "=== DMESG CAMERA ==="
dmesg | grep -iE 'imx890|imx581|imx709|s5k3p9|ak7377|dw9800|phb110|camss|cci|smmu|vcm|media0|dma_heap|salami_contig' | tail -n 80 || true
echo "=== DEV NODES ==="
ls -la /dev/dma_heap /dev/media* /dev/video* /dev/v4l-subdev* 2>&1 || true
echo "=== CAM LIST ==="
LIBCAMERA_LOG_LEVELS=*:WARN cam --list 2>&1 || true
echo "=== TIMER ==="
systemctl list-timers salami-rpmh-trial-return.timer --no-pager 2>&1 || true
echo "=== LOGINCTL ==="
loginctl list-sessions --no-legend 2>&1 || true
