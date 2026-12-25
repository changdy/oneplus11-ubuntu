#!/usr/bin/env bash
# Deploy the full Immich stack (NPU ML + Iris VPU + Adreno Vulkan) to /srv/immich on PHB110.
# Idempotent: preserves existing /srv/immich/.env secrets and library/database data on re-run.
# Never modifies boot partitions, GPT, host soc_id, or existing salami_net_guard rules.
set -euo pipefail

SRC_DIR=""
TARGET_DIR="/srv/immich"
SKIP_PULL=0
NO_START=0
GUARD_ONLY=0

usage() {
    cat <<'EOF'
Usage: sudo bash deploy-salami-immich.sh [options]
  --config-dir DIR   Source directory containing docker-compose.yml, .env.example, systemd/nft files
                     (defaults to <repo>/config/salami-immich)
  --target-dir DIR   Deployment root on phone (default: /srv/immich)
  --skip-pull        Do not pull remote postgres/valkey images if missing
  --no-start         Stage files, secrets, and systemd units without starting Immich
  --guard-only       Install and activate only salami-immich-guard (port 2283 cellular block)
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --config-dir) SRC_DIR="$2"; shift 2 ;;
        --target-dir) TARGET_DIR="$2"; shift 2 ;;
        --skip-pull) SKIP_PULL=1; shift ;;
        --no-start) NO_START=1; shift ;;
        --guard-only) GUARD_ONLY=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
done

if [[ -z "$SRC_DIR" ]]; then
    SCRIPT_DIR=$(cd -- "$(dirname -- "$0")" && pwd)
    SRC_DIR="$(cd -- "$SCRIPT_DIR/../.." && pwd)/config/salami-immich"
fi

[[ $EUID -eq 0 ]] || { echo "Run as root." >&2; exit 1; }
[[ $(dpkg --print-architecture) == arm64 ]] || { echo "Expected arm64 host." >&2; exit 1; }
grep -Fxq 'VERSION_CODENAME=resolute' /etc/os-release || { echo "Expected Ubuntu resolute." >&2; exit 1; }

for f in salami-immich-guard.nft salami-immich-guard.service; do
    [[ -f "$SRC_DIR/$f" ]] || { echo "Missing $SRC_DIR/$f" >&2; exit 1; }
done

# 1. Install and activate dedicated cellular firewall guard for port 2283 (input + Docker forward).
install -d -m 0755 /etc/salami
install -m 0644 "$SRC_DIR/salami-immich-guard.nft" /etc/salami/immich-guard.nft
install -m 0644 "$SRC_DIR/salami-immich-guard.service" /etc/systemd/system/salami-immich-guard.service
nft -c -f /etc/salami/immich-guard.nft
systemctl daemon-reload
systemctl enable --now salami-immich-guard.service
nft list table inet salami_immich_guard >/dev/null
echo "salami-immich-guard active."

if [[ $GUARD_ONLY -eq 1 ]]; then
    exit 0
fi

for f in docker-compose.yml .env.example salami-immich.service; do
    [[ -f "$SRC_DIR/$f" ]] || { echo "Missing $SRC_DIR/$f" >&2; exit 1; }
done

systemctl is-active --quiet docker.service || { echo "docker.service is not active." >&2; exit 1; }
systemctl is-active --quiet salami-cdsp-npu.service || { echo "WARNING: salami-cdsp-npu.service is not active." >&2; }

# Ensure at least 10 GiB free under /srv parent mount.
avail_kb=$(df -Pk "$(dirname -- "$TARGET_DIR")" | awk 'NR==2 {print $4}')
if (( avail_kb < 10 * 1024 * 1024 )); then
    echo "Insufficient free space under $(dirname -- "$TARGET_DIR"): ${avail_kb} KiB" >&2
    exit 1
fi

# 2. Prepare persistent storage directories.
install -d -m 0755 "$TARGET_DIR" "$TARGET_DIR/library" "$TARGET_DIR/postgres" "$TARGET_DIR/model-cache" "$TARGET_DIR/cache" "$TARGET_DIR/vk-cache" "$TARGET_DIR/libplacebo-cache"

# Copy pre-staged offline ML models + QNN context cache if live cache is empty.
if [[ -d /tmp/immich-ml-npu-work/cache ]] && [[ -z "$(ls -A "$TARGET_DIR/model-cache" 2>/dev/null || true)" ]]; then
    echo "Seeding $TARGET_DIR/model-cache from /tmp/immich-ml-npu-work/cache (cp -a)..."
    cp -a /tmp/immich-ml-npu-work/cache/. "$TARGET_DIR/model-cache/"
fi

# 3. Install compose file and generate .env with random DB_PASSWORD (never overwritten, never printed).
install -m 0644 "$SRC_DIR/docker-compose.yml" "$TARGET_DIR/docker-compose.yml"
if [[ ! -f "$TARGET_DIR/.env" ]]; then
    db_pw=$(python3 -c 'import secrets, string; print("".join(secrets.choice(string.ascii_letters + string.digits) for _ in range(32)))')
    umask 077
    sed -e "s|^DB_PASSWORD=.*|DB_PASSWORD=${db_pw}|" \
        -e "s|^UPLOAD_LOCATION=.*|UPLOAD_LOCATION=${TARGET_DIR}/library|" \
        -e "s|^DB_DATA_LOCATION=.*|DB_DATA_LOCATION=${TARGET_DIR}/postgres|" \
        -e "s|^IMMICH_ML_CACHE=.*|IMMICH_ML_CACHE=${TARGET_DIR}/model-cache|" \
        -e "s|^IMMICH_SERVER_CACHE=.*|IMMICH_SERVER_CACHE=${TARGET_DIR}/cache|" \
        "$SRC_DIR/.env.example" > "$TARGET_DIR/.env"
    chmod 0600 "$TARGET_DIR/.env"
    echo "Generated $TARGET_DIR/.env (mode 0600)."
else
    chmod 0600 "$TARGET_DIR/.env"
    echo "Keeping existing $TARGET_DIR/.env."
fi

# Read non-secret image variables from .env without echoing secrets.
pg_img=$(awk -F= '/^POSTGRES_IMAGE=/{sub(/^POSTGRES_IMAGE=/,""); print}' "$TARGET_DIR/.env")
vk_img=$(awk -F= '/^VALKEY_IMAGE=/{sub(/^VALKEY_IMAGE=/,""); print}' "$TARGET_DIR/.env")
srv_img=$(awk -F= '/^IMMICH_SERVER_IMAGE=/{sub(/^IMMICH_SERVER_IMAGE=/,""); print}' "$TARGET_DIR/.env")
ml_img=$(awk -F= '/^IMMICH_ML_IMAGE=/{sub(/^IMMICH_ML_IMAGE=/,""); print}' "$TARGET_DIR/.env")

# 4. Pull remote infra images if missing.
if [[ $SKIP_PULL -eq 0 ]]; then
    for img in "$pg_img" "$vk_img"; do
        if [[ -n "$img" ]] && ! docker image inspect "$img" >/dev/null 2>&1; then
            echo "Pulling $img..."
            docker pull "$img"
        fi
    done
fi

# 5. Validate compose config (quietly to avoid printing DB_PASSWORD).
docker compose -f "$TARGET_DIR/docker-compose.yml" --env-file "$TARGET_DIR/.env" config -q
echo "docker compose config validated."

# 6. Install systemd service with After=salami-cdsp-npu.service docker.service ordering.
install -m 0644 "$SRC_DIR/salami-immich.service" /etc/systemd/system/salami-immich.service
if [[ "$TARGET_DIR" != "/srv/immich" ]]; then
    sed -i "s|/srv/immich|${TARGET_DIR}|g" /etc/systemd/system/salami-immich.service
fi
systemctl daemon-reload
systemctl enable salami-immich.service

if [[ $NO_START -eq 1 ]]; then
    echo "Staged successfully (--no-start)."
    exit 0
fi

# Verify local images exist before starting.
for img in "$srv_img" "$ml_img"; do
    if [[ -n "$img" ]] && ! docker image inspect "$img" >/dev/null 2>&1; then
        echo "ERROR: Local image '$img' is not loaded in Docker." >&2
        exit 1
    fi
done

# 7. Start stack and wait for health & HTTP ping.
systemctl start salami-immich.service

echo "Waiting for Immich HTTP ping on 127.0.0.1:2283..."
ok=0
for i in $(seq 1 90); do
    if curl -fsS -m 3 http://127.0.0.1:2283/api/server/ping 2>/dev/null | grep -q 'pong'; then
        ok=1
        break
    fi
    sleep 2
done
if [[ $ok -ne 1 ]]; then
    echo "ERROR: Immich did not respond with pong within 180s." >&2
    docker compose -f "$TARGET_DIR/docker-compose.yml" ps >&2 || true
    exit 1
fi

echo "Immich ping OK. Container status:"
docker compose -f "$TARGET_DIR/docker-compose.yml" ps
