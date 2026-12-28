#!/usr/bin/env bash
set -u
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
echo "=== TIME $(date -Iseconds) ==="
grep -E ' (overlay|/run/salami-server-trial/lower) ' /proc/mounts || true
for d in /sys/block/sd*/ro; do printf '%s=%s ' "$(basename "$(dirname "$d")")" "$(cat "$d")"; done; echo ""
cat /run/salami-server-trial/boot-id 2>/dev/null || echo "NO_BOOT_ID"
systemctl status salami-camera-bringup.service --no-pager -n 20 2>&1 || true
systemctl list-timers salami-rpmh-trial-return.timer --no-pager 2>&1 || true
ls -la /dev/dma_heap /dev/media0 2>&1 || true
echo "=== IF SERVICE NOT DONE YET, WAIT UP TO 30s ==="
for i in $(seq 1 15); do
    test -e /dev/media0 && test -L /dev/dma_heap/linux,cma && break
    sleep 2
done
echo "=== LSMOD ==="
lsmod | grep -E 'cci|imx890|phb110|camss|system_heap|cma_heap' || true
echo "=== CAM LIST ==="
LIBCAMERA_LOG_LEVELS=*:WARN cam --list 2>&1 || true
echo "=== TEST IMX890 (-c 4) FIRST (STANDALONE) ==="
LIBCAMERA_LOG_LEVELS=*:WARN timeout 20 cam -c 4 --capture=5 2>&1 || echo "CAM_CAP_RC(4)=$?"
echo "=== DMESG IMX890 ==="
dmesg | grep -iE 'imx890|csiphy2|cci|camss|vcm|warn|err|timeout' | tail -n 25 || true
echo "=== GREETD PIPEWIRE ==="
sudo -u _greetd env XDG_RUNTIME_DIR=/run/user/100 wpctl status 2>&1 | sed -n '/Video/,$p' || true
echo "=== READY_FOR_UI $(date -Iseconds) ==="
