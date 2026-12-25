#!/usr/bin/env bash
# Read-only live verifier for hardware-accelerated Immich on OnePlus 11 PHB110.
# Checks host isolation, watchdog state, CDSP/NPU, cellular guard, all 4 containers,
# Iris VPU + Turnip Vulkan inside immich_server, and QNN NPU hook inside immich_machine_learning.
set -euo pipefail

TARGET_DIR="/srv/immich"
while [[ $# -gt 0 ]]; do
    case "$1" in
        --target-dir) TARGET_DIR="$2"; shift 2 ;;
        -h|--help) echo "Usage: sudo bash $0 [--target-dir /srv/immich]"; exit 0 ;;
        *) echo "Unknown option: $1" >&2; exit 2 ;;
    esac
done

[[ $EUID -eq 0 ]] || { echo "Run as root (sudo bash $0)." >&2; exit 1; }
fail() { printf '[verify] FAIL: %s\n' "$*" >&2; exit 1; }
ok()   { printf '[verify] OK: %s\n' "$*"; }
warn() { printf '[verify] WARN: %s\n' "$*"; }

echo "=== 1. Host Identity & Isolation ==="
tr '\000' '\n' < /sys/firmware/devicetree/base/compatible | grep -Fxq oneplus,salami || fail "not oneplus,salami"
host_soc=$(< /sys/devices/soc0/soc_id)
host_mach=$(< /sys/devices/soc0/machine)
[[ $host_soc == 519 && $host_mach == SM8550 ]] || fail "host soc_id=$host_soc machine=$host_mach (expected 519/SM8550)"
[[ ! -e /usr/lib/rfsa ]] || fail "/usr/lib/rfsa leaked onto host"
ok "host_isolation=ok (soc_id=$host_soc machine=$host_mach host_rfsa=absent)"

echo "=== 2. Watchdog Status ==="
nmi=$(cat /proc/sys/kernel/nmi_watchdog 2>/dev/null || echo missing)
hlp=$(cat /proc/sys/kernel/hardlockup_panic 2>/dev/null || echo missing)
wdev=$(systemctl show -p WatchdogDevice --value 2>/dev/null || true)
wping=$(systemctl show -p WatchdogLastPingTimestamp --value 2>/dev/null || true)
if [[ $nmi == 1 && $hlp == 1 && -n $wdev ]]; then
    ok "watchdog=active (nmi_watchdog=$nmi hardlockup_panic=$hlp dev=$wdev last_ping='$wping')"
else
    warn "watchdog=partial (nmi_watchdog=$nmi hardlockup_panic=$hlp dev=${wdev:-none})"
fi

echo "=== 3. Systemd Units & Firewall ==="
for svc in docker.service salami-cdsp-npu.service salami-immich-guard.service salami-immich.service; do
    systemctl is-active --quiet "$svc" || fail "$svc is not active"
done
nft list table inet salami_immich_guard >/dev/null 2>&1 || fail "nft table salami_immich_guard missing"
if dmesg | grep -i 'ordering cycle' >/dev/null; then
    fail "systemd ordering cycle detected in dmesg"
fi
failed_cnt=$(systemctl --failed --no-legend | wc -l)
[[ $failed_cnt -eq 0 ]] || warn "systemd has $failed_cnt failed unit(s)"
ok "systemd_and_guard=ok (failed_units=$failed_cnt ordering_cycle=0)"

echo "=== 4. CDSP / FastRPC Runtime ==="
[[ -c /dev/fastrpc-cdsp && -c /dev/dma_heap/system ]] || fail "missing /dev/fastrpc-cdsp or /dev/dma_heap/system"
if [[ -x /usr/lib/salami-npu/salami-cdsp-npu.sh ]]; then
    /usr/lib/salami-npu/salami-cdsp-npu.sh status >/dev/null || fail "salami-cdsp-npu status check failed"
fi
ok "cdsp_runtime=ok"

echo "=== 5. Containers Health ==="
for c in immich_server immich_machine_learning immich_postgres immich_redis; do
    st=$(docker inspect -f '{{.State.Status}}|{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$c" 2>/dev/null || echo missing)
    [[ $st == "running|healthy" ]] || fail "$c state=$st (expected running|healthy)"
done
ok "containers=4/4_healthy"

echo "=== 6. immich_server (Iris VPU + Adreno Turnip Vulkan) ==="
docker exec immich_server sh -ec '
  test -e /dev/video0 -a -e /dev/video1 -a -e /dev/dri/renderD128
  test -f /opt/salami-media/freedreno_icd.json
  /usr/local/bin/ffmpeg -hide_banner -encoders 2>/dev/null | grep h264_v4l2m2m >/dev/null
  /usr/local/bin/ffmpeg -hide_banner -encoders 2>/dev/null | grep hevc_v4l2m2m >/dev/null
  grep -q V4l2m2mHwDecodeConfig /usr/src/app/server/dist/utils/media.js
' || fail "immich_server hardware media check failed"
ping_srv=$(curl -fsS --max-time 5 http://127.0.0.1:2283/api/server/ping || true)
[[ $ping_srv == *'"pong"'* ]] || fail "immich_server ping failed: $ping_srv"
ok "immich_server_hw=ok (ping=$ping_srv)"

echo "=== 7. immich_machine_learning (Hexagon v73 NPU + QNN Lock) ==="
ml_out=$(docker exec -i immich_machine_learning python3 - <<'PYEOF'
import os, pathlib, urllib.request
assert pathlib.Path("/dev/fastrpc-cdsp").exists(), "missing /dev/fastrpc-cdsp"
soc = pathlib.Path("/sys/devices/soc0/soc_id").read_text().strip()
mach = pathlib.Path("/sys/devices/soc0/machine").read_text().strip()
assert soc == "603" and mach == "QCS8550", f"unexpected container identity {soc}/{mach}"
assert os.environ.get("MACHINE_LEARNING_REQUEST_THREADS") == "1", f"REQUEST_THREADS={os.environ.get('MACHINE_LEARNING_REQUEST_THREADS')}"
import salami_qnn_hook
from immich_ml.sessions import ort as ort_mod
assert hasattr(salami_qnn_hook, "_QNN_LOCK"), "missing _QNN_LOCK"
assert ort_mod.OrtGraph.__init__.__name__ == "patched_ort_graph_init", f"OrtGraph init={ort_mod.OrtGraph.__init__.__name__}"
ping = urllib.request.urlopen("http://127.0.0.1:3003/ping", timeout=5).read().decode().strip()
assert ping == "pong", f"ml ping={ping!r}"
print(f"soc={soc} mach={mach} req_threads=1 hook=ok ping={ping}")
PYEOF
) || fail "immich_machine_learning NPU check failed: $ml_out"
ok "immich_ml_npu=ok ($ml_out)"

echo "=== 8. Deployment Directory Check ==="
[[ -f "$TARGET_DIR/docker-compose.yml" && -f "$TARGET_DIR/.env" ]] || fail "missing compose/.env under $TARGET_DIR"
marker_cnt=$(find "$TARGET_DIR/library" -maxdepth 2 -name '.immich' 2>/dev/null | wc -l)
ok "storage=ok (target=$TARGET_DIR immich_markers=$marker_cnt)"

echo "IMMICH_HW_VERIFY_PASS"
