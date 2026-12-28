#!/usr/bin/env bash
set -u
echo "=== TIME $(date -Iseconds) ==="
echo "=== TEST 1: DmaBufAllocator DEBUG ==="
LIBCAMERA_LOG_LEVELS=DmaBufAllocator:DEBUG,IPASoft:DEBUG,SimplePipeline:DEBUG timeout 15 cam -c 1 --capture=5 2>&1 | head -n 60
echo "=== TEST 2: hide /dev/dma_heap/reserved temporarily (rename? no, test symlink linux,cma first) ==="
ls -la /dev/dma_heap
cat /sys/kernel/debug/cma/*/used 2>/dev/null || true
grep -i cma /proc/meminfo
echo "=== TEST 3: check /run/user ==="
ls -la /run/user/
