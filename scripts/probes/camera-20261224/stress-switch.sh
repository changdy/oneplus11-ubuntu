#!/usr/bin/env bash
set -u
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
echo "=== STRESS SWITCH START $(date -Iseconds) ==="
for i in $(seq 1 20); do
    test -e /dev/media0 && test -L /dev/dma_heap/linux,cma && break
    sleep 2
done
cat /run/salami-server-trial/boot-id 2>/dev/null || echo "NO_BOOT_ID"
echo "=== DMESG MARKER ==="
START_LINE=$(dmesg | wc -l)
echo "START_LINE=$START_LINE"

# Verify camera mapping: 1=s5k3p9, 2=imx709, 3=imx581, 4=imx890
LIBCAMERA_LOG_LEVELS=*:ERROR cam --list 2>&1

# 12 switches covering back-to-back (<0.5s) AND autosuspend (>2s) across all 4 cameras,
# explicitly stressing imx581 (3) <-> imx890 (4) on cci0 multiple times!
SEQ="4 3 4 3 4 1 3 4 2 3 4 1"
PASS=0
FAIL=0
STEP=0
for idx in $SEQ; do
    STEP=$((STEP + 1))
    if [ "$STEP" = "5" ] || [ "$STEP" = "9" ]; then
        echo "--- sleep 2.2s (autosuspend) ---"
        sleep 2.2
    fi
    echo "--- Switch $STEP/12: cam -c $idx --capture=5 ($(date +%H:%M:%S.%3N)) ---"
    OUT=$(LIBCAMERA_LOG_LEVELS=*:ERROR timeout 20 cam -c "$idx" --capture=5 2>&1)
    RC=$?
    echo "$OUT" | grep -E 'Using camera|Capture |seq: 00000[04]|ERROR|Failed|timeout' || echo "$OUT" | tail -n 5
    echo "SWITCH_RC($STEP,c=$idx)=$RC"
    if [ "$RC" = "0" ] && echo "$OUT" | grep -q 'seq: 000004'; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
done

echo "--- Extra: GStreamer libcamerasrc CPU SoftISP ---"
LIBCAMERA_SOFTISP_MODE=cpu LIBCAMERA_LOG_LEVELS=*:ERROR timeout 15 gst-launch-1.0 libcamerasrc ! video/x-raw,width=640,height=480 ! fakesink num-buffers=5 2>&1 | tail -n 8
GST_RC=${PIPESTATUS[0]}
echo "GST_RC=$GST_RC"

echo "=== SUMMARY PASS=$PASS/12 FAIL=$FAIL GST_RC=$GST_RC ==="
echo "=== NEW DMESG ERRORS/WARNINGS ==="
dmesg | tail -n "+$((START_LINE + 1))" | grep -iE 'timeout|err|fail|warn|call_s_stream|smmu|fault|ecc=[1-9]|crc=[1-9]|overflow=[1-9]|unmap.*abort' || echo "ZERO_NEW_ERRORS"
echo "=== NEW DMESG SUMMARY COUNTS ==="
dmesg | tail -n "+$((START_LINE + 1))" | grep -E 'imx890.*frame count|stop=0 rails=0|done_irqs=' | tail -n 30 || true
echo "=== STRESS SWITCH END $(date -Iseconds) ==="
