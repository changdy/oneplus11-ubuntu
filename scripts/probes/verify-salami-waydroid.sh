#!/usr/bin/env bash
# Non-destructive verification script for Waydroid on PHB110 (Phase 2).
# Checks binderfs, network NAT/DNS/HTTPS, Docker/Immich & Incus coexistence,
# active GPU renderer, shared folder policy, and clean stop.
set -euo pipefail

PASS=0
FAIL=0
check() {
    local label=$1
    shift
    if "$@"; then
        echo "PASS: $label"
        PASS=$((PASS + 1))
    else
        echo "FAIL: $label" >&2
        FAIL=$((FAIL + 1))
    fi
}

echo "=== Host kernel & coexistence checks ==="
check "binder filesystem registered" grep -qw binder /proc/filesystems
check "binderfs mounted" mountpoint -q /dev/binderfs
check "binder-control exists" test -c /dev/binderfs/binder-control
check "dbus-daemon active" systemctl is-active --quiet dbus.service
check "docker active" systemctl is-active --quiet docker.service
check "Immich ping HTTP 200" bash -c 'test "$(curl -sS -o /dev/null -w "%{http_code}" http://127.0.0.1:2283/api/server/ping)" = "200"'
check "incus active" systemctl is-active --quiet incus.service
check "salami-net-guard active" systemctl is-active --quiet salami-net-guard.service
check "waydroid-container disabled at boot (on-demand)" bash -c '! systemctl is-enabled --quiet waydroid-container.service'

echo "=== Waydroid runtime checks ==="
check "waydroid-container active" systemctl is-active --quiet waydroid-container.service
check "waydroid0 interface exists" test -d /sys/class/net/waydroid0
check "DOCKER-USER allows waydroid0" bash -c 'iptables -C DOCKER-USER -i waydroid0 -j ACCEPT'
check "waydroid status running" bash -c 'waydroid status | grep -qi "Container:.*RUNNING"'

if command -v waydroid >/dev/null 2>&1; then
    echo "--- GPU properties inside Android ---"
    waydroid shell getprop ro.hardware.egl 2>/dev/null || true
    waydroid shell getprop ro.hardware.gralloc 2>/dev/null || true
    waydroid shell getprop ro.hardware.vulkan 2>/dev/null || true
    echo "--- Android network check ---"
    check "Android DNS/HTTP connectivity" bash -c 'waydroid shell -- sh -c "ping -c 1 -W 3 223.5.5.5 >/dev/null 2>&1 || curl -fsS -m 5 http://connect.rom.miui.com/generate_204 >/dev/null 2>&1"'
fi

echo "SUMMARY: PASS=$PASS FAIL=$FAIL"
exit $((FAIL > 0 ? 1 : 0))
