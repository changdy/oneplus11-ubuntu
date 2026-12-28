#!/usr/bin/env bash
set -u
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
for i in $(seq 1 20); do
    test -e /dev/media0 && test -L /dev/dma_heap/linux,cma && break
    sleep 2
done
cat /run/salami-server-trial/boot-id 2>/dev/null || echo "NO_BOOT_ID"
cat /etc/systemd/user/wireplumber.service.d/99-salami-camera.conf
ls -la /dev/media0 /dev/dma_heap/linux,cma
systemctl list-timers salami-rpmh-trial-return.timer --no-pager
sudo -u _greetd env XDG_RUNTIME_DIR=/run/user/100 wpctl status 2>&1 | sed -n '/Video/,$p' || true
echo "READY"
