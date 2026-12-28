#!/usr/bin/env bash
set -u
echo "=== TIME $(date -Iseconds) ==="
echo "=== DMESG CAMERA/CCI/WARN ==="
dmesg | grep -iE 'imx890|imx581|imx709|s5k3p9|ak7377|dw9800|camss|cci|smmu|warn|call_s_stream|error|timeout|hang|oops' | tail -n 80 || true
echo "=== SALAMI WIREPLUMBER LOG ==="
sudo -u salami env XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus journalctl --user -u wireplumber -n 40 --no-pager 2>&1 || true
echo "=== SALAMI WPCTL ==="
sudo -u salami env XDG_RUNTIME_DIR=/run/user/1000 wpctl status 2>&1 | sed -n '/Video/,$p' || true
echo "=== END ==="
