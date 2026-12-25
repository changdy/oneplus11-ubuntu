#!/usr/bin/env bash
# One-shot orchestrator for deploying hardware-accelerated Immich (Adreno 740 Vulkan +
# Qualcomm Iris VPU + Hexagon v73 NPU) on OnePlus 11 PHB110 (Ubuntu 26.04 resolute ARM64).
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "$0")" && pwd)
CHECK_ONLY=0
NPU_STAGED=""
QNN_SKEL=""
BASE_IMAGE="ghcr.io/immich-app/immich-server:v4.0.1"
ML_IMAGE="immich-machine-learning:qnn"
TARGET_DIR="/srv/immich"
SKIP_BUILD=0
SKIP_PULL=0
NO_VERIFY=0

usage() {
    cat <<'EOF'
Usage: sudo bash deploy-all.sh [options]
  --check-only        Run read-only host preflight checks and exit
  --npu-staged DIR    Install/replace /usr/lib/salami-npu from staged CDSP/FastRPC dir
  --qnn-skel PATH     Optional path to libQnnHtpV73Skel.so matching ML image QNN version
  --base-image IMAGE  Upstream immich-server base image (default: ghcr.io/immich-app/immich-server:v4.0.1)
  --ml-image IMAGE    Local/pullable QNN ML image tag (default: immich-machine-learning:qnn)
  --target-dir DIR    Deployment root on phone (default: /srv/immich)
  --skip-build        Reuse existing local immich-server:salami-hw image
  --skip-pull         Offline mode: do not pull remote base/postgres/valkey images
  --no-verify         Skip final verify-immich-hw.sh check
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --check-only) CHECK_ONLY=1; shift ;;
        --npu-staged) NPU_STAGED="$2"; shift 2 ;;
        --qnn-skel) QNN_SKEL="$2"; shift 2 ;;
        --base-image) BASE_IMAGE="$2"; shift 2 ;;
        --ml-image) ML_IMAGE="$2"; shift 2 ;;
        --target-dir) TARGET_DIR="$2"; shift 2 ;;
        --skip-build) SKIP_BUILD=1; shift ;;
        --skip-pull) SKIP_PULL=1; shift ;;
        --no-verify) NO_VERIFY=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
done

fail() { printf '[deploy-all] ERROR: %s\n' "$*" >&2; exit 1; }
ok()   { printf '[deploy-all] OK: %s\n' "$*"; }
warn() { printf '[deploy-all] WARN: %s\n' "$*"; }

echo "=== 1. Host Preflight ==="
if [[ $CHECK_ONLY -eq 0 && $EUID -ne 0 ]]; then
    fail "Run as root (sudo bash deploy-all.sh ...)"
fi

if [[ -r /sys/firmware/devicetree/base/compatible ]]; then
    tr '\000' '\n' < /sys/firmware/devicetree/base/compatible | grep -Fxq oneplus,salami ||
        fail "Device tree does not match oneplus,salami"
    ok "device=oneplus,salami"
else
    fail "Missing /sys/firmware/devicetree/base/compatible"
fi

arch=$(dpkg --print-architecture)
[[ $arch == arm64 ]] || fail "Expected arm64, got $arch"
grep -Fxq 'VERSION_CODENAME=resolute' /etc/os-release || fail "Expected Ubuntu resolute"
ok "os=ubuntu-resolute arch=$arch"

systemctl is-active --quiet docker.service || fail "docker.service is not active"
ok "docker.service=active"

for dev in /dev/video0 /dev/video1 /dev/dri/renderD128; do
    [[ -e $dev ]] || fail "Missing required media device: $dev"
done
ok "media_devices=/dev/video0,/dev/video1,/dev/dri/renderD128"

command -v ffmpeg >/dev/null || fail "Host /usr/bin/ffmpeg not found"
host_encoders=$(ffmpeg -hide_banner -encoders 2>/dev/null || true)
grep -q 'h264_v4l2m2m' <<<"$host_encoders" ||
    fail "Host ffmpeg lacks h264_v4l2m2m (install +salami1 libavcodec62/FFmpeg first)"
grep -q 'hevc_v4l2m2m' <<<"$host_encoders" ||
    fail "Host ffmpeg lacks hevc_v4l2m2m (install +salami1 libavcodec62/FFmpeg first)"
ok "host_ffmpeg=v4l2m2m_ready (libavcodec62=$(dpkg-query -W -f='${Version}' libavcodec62 2>/dev/null || echo unknown))"

[[ -e /usr/lib/aarch64-linux-gnu/libvulkan_freedreno.so ]] ||
    fail "Missing Turnip Vulkan ICD (/usr/lib/aarch64-linux-gnu/libvulkan_freedreno.so)"
ok "host_mesa_turnip=$(dpkg-query -W -f='${Version}' mesa-vulkan-drivers 2>/dev/null || echo unknown)"

if [[ -f /usr/lib/salami-npu/fastrpc-rootpd/cdsprpcd ]]; then
    ok "npu_runtime=/usr/lib/salami-npu (installed)"
else
    warn "npu_runtime=/usr/lib/salami-npu not yet installed (pass --npu-staged DIR when deploying)"
fi

if [[ -r /proc/sys/kernel/nmi_watchdog && $(< /proc/sys/kernel/nmi_watchdog) == 1 ]]; then
    ok "watchdog_hardlockup=enabled"
else
    warn "watchdog_hardlockup=disabled (recommended: unified-wdt kernel)"
fi

wdt_dev=$(systemctl show -p WatchdogDevice --value 2>/dev/null || true)
if [[ -n $wdt_dev ]]; then
    ok "systemd_watchdog_device=$wdt_dev"
else
    warn "systemd_watchdog_device=none (recommended: softdog + RuntimeWatchdogSec=60s)"
fi

if [[ $CHECK_ONLY -eq 1 ]]; then
    if [[ $EUID -eq 0 ]]; then
        docker network inspect bridge >/dev/null 2>&1 && ok "docker_bridge=present" ||
            warn "docker_bridge=missing (ensure phb110-dockerd pairs running kernel)"
    else
        ok "docker_bridge=skipped (non-root --check-only)"
    fi
    echo "IMMICH_PREFLIGHT_PASS"
    exit 0
fi

docker network inspect bridge >/dev/null 2>&1 ||
    fail "Docker default bridge network missing; ensure phb110-dockerd pairs the running kernel"
ok "docker_bridge=present"

echo "=== 2. NPU Runtime (Hexagon v73 CDSP + FastRPC + QNN Hook) ==="
if [[ -n $NPU_STAGED ]]; then
    args=("$NPU_STAGED")
    [[ -n $QNN_SKEL ]] && args+=("$QNN_SKEL")
    bash "$SCRIPT_DIR/npu/install-salami-npu.sh" "${args[@]}"
elif [[ -x /usr/lib/salami-npu/fastrpc-rootpd/cdsprpcd ]]; then
    echo "Refreshing /usr/lib/salami-npu scripts/hooks and salami-cdsp-npu.service in-place..."
    install -d -m 0755 /usr/lib/salami-npu/hook
    install -m 0755 "$SCRIPT_DIR/npu/salami-cdsp-npu.sh" /usr/lib/salami-npu/salami-cdsp-npu.sh
    install -m 0644 "$SCRIPT_DIR/npu/salami_qnn_hook.py" /usr/lib/salami-npu/hook/salami_qnn_hook.py
    install -m 0644 "$SCRIPT_DIR/npu/sitecustomize.py" /usr/lib/salami-npu/hook/sitecustomize.py
    install -m 0644 "$SCRIPT_DIR/npu/docker-compose.immich-ml-npu.yml" /usr/lib/salami-npu/docker-compose.immich-ml-npu.yml
    install -m 0644 "$SCRIPT_DIR/npu/salami-cdsp-npu.service" /etc/systemd/system/salami-cdsp-npu.service
    systemctl daemon-reload
    ok "npu_hooks_refreshed"
else
    fail "/usr/lib/salami-npu not installed. Re-run with --npu-staged DIR (containing cdsp-firmware/CDSP-SHA256SUMS, fastrpc-rootpd/cdsprpcd, deps/)."
fi

systemctl enable --now salami-cdsp-npu.service
for _ in $(seq 1 30); do
    [[ -c /dev/fastrpc-cdsp && -f /run/salami-npu/fake_soc_id ]] && break
    sleep 1
done
[[ -c /dev/fastrpc-cdsp && -f /run/salami-npu/fake_soc_id ]] ||
    fail "salami-cdsp-npu.service did not expose /dev/fastrpc-cdsp and /run/salami-npu/fake_soc_id"
ok "cdsp_npu=ready"

echo "=== 3. Build immich-server:salami-hw (Iris V4L2M2M + Adreno Turnip Vulkan) ==="
if [[ $SKIP_BUILD -eq 1 ]]; then
    docker image inspect immich-server:salami-hw >/dev/null 2>&1 ||
        fail "--skip-build given but local image immich-server:salami-hw not found"
    ok "server_hw_build=skipped (reusing existing immich-server:salami-hw)"
else
    if ! docker image inspect "$BASE_IMAGE" >/dev/null 2>&1; then
        if [[ $SKIP_PULL -eq 1 ]]; then
            fail "Base image $BASE_IMAGE not loaded locally and --skip-pull set"
        fi
        docker pull "$BASE_IMAGE"
    fi
    build_ctx=$(mktemp -d)
    trap 'rm -rf "$build_ctx"' EXIT
    cp -a "$SCRIPT_DIR/server-hw/." "$build_ctx/"
    bash "$build_ctx/harvest-salami-media.sh" "$build_ctx/salami-media.tar"
    docker build --no-cache --build-arg "BASE_IMAGE=$BASE_IMAGE" -t immich-server:salami-hw "$build_ctx"
    rm -rf "$build_ctx"
    trap - EXIT
    ok "server_hw_build=done"
fi

docker image inspect "$ML_IMAGE" >/dev/null 2>&1 ||
    fail "ML image '$ML_IMAGE' not loaded in Docker. Load immich-machine-learning:qnn before starting stack."

echo "=== 4. Deploy Immich Stack ==="
stack_args=(--config-dir "$SCRIPT_DIR/stack" --target-dir "$TARGET_DIR")
[[ $SKIP_PULL -eq 1 ]] && stack_args+=(--skip-pull)
bash "$SCRIPT_DIR/stack/deploy-salami-immich.sh" "${stack_args[@]}"

if [[ $NO_VERIFY -eq 0 ]]; then
    echo "=== 5. Verify Deployed Hardware Stack ==="
    bash "$SCRIPT_DIR/verify-immich-hw.sh" --target-dir "$TARGET_DIR"
fi

echo "IMMICH_DEPLOY_ALL_PASS"
