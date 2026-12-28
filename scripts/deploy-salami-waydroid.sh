#!/usr/bin/env bash
# Idempotent PHB110 Waydroid setup script (Phase 2 on-device execution).
# Design choices confirmed with owner:
# - Vanilla Android 13 ARM64 image (no Google services)
# - On-demand manual mode (waydroid-container.service disabled at boot)
# - Full-UI desktop mode (multi_windows=false)
# - Clipboard sync + personal folder sharing (excluding Immich/system dirs)
# - GPU hardware acceleration first, with easy SwiftShader fallback helper
# - Safe coexistence with Docker/Immich, Incus, dbus-daemon, and 20 held +salami packages
set -euo pipefail

if [[ $EUID != 0 ]]; then
    echo "Run as root on the target PHB110 phone." >&2
    exit 2
fi

REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd)
HELD_FILE="$REPO_ROOT/config/salami-held-packages.txt"
TARGET_USER="${SALAMI_USER:-salami}"
WAYDROID_TYPE="${WAYDROID_IMAGE_TYPE:-VANILLA}"
SHARE_MODE="${WAYDROID_SHARE_MODE:-personal}" # personal | downloads | none
SKIP_INIT=0

while (( $# > 0 )); do
    case "$1" in
        --share-downloads-only) SHARE_MODE=downloads; shift ;;
        --share-none) SHARE_MODE=none; shift ;;
        --skip-init) SKIP_INIT=1; shift ;;
        --image-type) WAYDROID_TYPE="${2:?missing type}"; shift 2 ;;
        *) echo "Unknown option: $1" >&2; exit 2 ;;
    esac
done

echo "=== [1/7] Prechecks: BinderFS, D-Bus, held packages ==="
if ! grep -qw binder /proc/filesystems; then
    echo "ERROR: running kernel lacks binder filesystem support. Boot unified-binder first." >&2
    exit 1
fi
if ! systemctl is-active --quiet dbus.service; then
    echo "ERROR: dbus.service (dbus-daemon) is not active." >&2
    exit 1
fi
if dpkg-query -W -f='${Status}\n' dbus-broker 2>/dev/null | grep -qx 'install ok installed'; then
    echo "ERROR: dbus-broker is installed; aborting." >&2
    exit 1
fi
if [[ -f "$HELD_FILE" ]]; then
    expected_held=$(grep -vE '^\s*(#|$)' "$HELD_FILE" | LC_ALL=C sort)
    actual_held=$(apt-mark showhold | LC_ALL=C sort)
    while IFS= read -r pkg; do
        if ! grep -Fxq "$pkg" <<< "$actual_held"; then
            echo "ERROR: held package '$pkg' is not held!" >&2
            exit 1
        fi
    done <<< "$expected_held"
    echo "Held packages check passed."
fi

echo "=== [2/7] Ensure /dev/binderfs is mounted ==="
mkdir -p /dev/binderfs
if ! mountpoint -q /dev/binderfs; then
    mount -t binder binder /dev/binderfs
fi
test -c /dev/binderfs/binder-control

echo "=== [3/7] Configure APT source if needed & safe dry-run install ==="
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
if ! apt-cache show waydroid >/dev/null 2>&1; then
    echo "waydroid not in default Ubuntu repos; adding official repo.waydro.id"
    install -d -m 0755 /etc/apt/keyrings
    apt-get install -y --no-install-recommends curl ca-certificates
    curl -fsSL https://repo.waydro.id/waydroid.gpg -o /etc/apt/keyrings/waydroid.gpg
    chmod 0644 /etc/apt/keyrings/waydroid.gpg
    # Try matching Ubuntu codename first; fall back to noble if resolute is unpublished.
    codename=$(. /etc/os-release && echo "$VERSION_CODENAME")
    if ! curl -fsI "https://repo.waydro.id/dists/${codename}/Release" >/dev/null 2>&1; then
        echo "repo.waydro.id has no '${codename}' suite yet; using 'noble'."
        codename="noble"
    fi
    cat > /etc/apt/sources.list.d/waydroid.list <<EOF
deb [signed-by=/etc/apt/keyrings/waydroid.gpg] https://repo.waydro.id/ ${codename} main
EOF
    apt-get update -qq
fi

pkgs=(waydroid wl-clipboard)
if apt-cache show python3-pyclip >/dev/null 2>&1; then
    pkgs+=(python3-pyclip)
fi

sim=$(apt-get install -s --no-install-recommends "${pkgs[@]}")
if grep -E '^(Remv|Purg) ' <<< "$sim"; then
    echo "ERROR: apt simulation wants to remove packages! Aborting." >&2
    echo "$sim" >&2
    exit 1
fi
if grep -Eq '^Inst dbus-broker ' <<< "$sim"; then
    echo "ERROR: apt simulation would install dbus-broker! Aborting." >&2
    exit 1
fi
if [[ -f "$HELD_FILE" ]]; then
    while IFS= read -r pkg; do
        if grep -Eq "^Inst ${pkg} " <<< "$sim"; then
            echo "ERROR: apt simulation would modify held package '${pkg}'! Aborting." >&2
            exit 1
        fi
    done <<< "$expected_held"
fi
if grep -Eq '^Inst (incus|docker-ce|containerd\.io) ' <<< "$sim"; then
    echo "ERROR: apt simulation would modify Incus or Docker packages! Aborting." >&2
    exit 1
fi

apt-get install -y --no-install-recommends "${pkgs[@]}"

echo "=== [4/7] Enforce on-demand mode & patch networking compatibility ==="
systemctl disable waydroid-container.service 2>/dev/null || true
systemctl stop waydroid-container.service 2>/dev/null || true

# Ensure Waydroid uses nftables backend cleanly when iptables-legacy mangle CHECKSUM is absent,
# and hook Docker DOCKER-USER coexistence right after waydroid0 is created.
wnet=/usr/lib/waydroid/data/scripts/waydroid-net.sh
if [[ -f "$wnet" ]]; then
    if grep -q '^LXC_USE_NFT=' "$wnet"; then
        sed -i 's/^LXC_USE_NFT=.*/LXC_USE_NFT="true"/' "$wnet"
        echo "Set LXC_USE_NFT=\"true\" in $wnet"
    fi
    if ! grep -Fq '/usr/local/sbin/salami-waydroid-docker-coexist.sh' "$wnet"; then
        python3 - "$wnet" <<'PY'
from pathlib import Path
import sys
p = Path(sys.argv[1])
txt = p.read_text()
needle = "    start)\n        start\n"
repl = "    start)\n        start\n        /usr/local/sbin/salami-waydroid-docker-coexist.sh --once || true\n"
if needle in txt:
    p.write_text(txt.replace(needle, repl, 1))
PY
        echo "Hooked salami-waydroid-docker-coexist.sh into $wnet"
    fi
fi

# Install Docker coexistence helper & systemd unit.
install -m 0755 "$REPO_ROOT/scripts/salami-waydroid-docker-coexist.sh" /usr/local/sbin/salami-waydroid-docker-coexist.sh
install -m 0644 "$REPO_ROOT/config/salami-waydroid/salami-waydroid-docker-coexist.service" /etc/systemd/system/salami-waydroid-docker-coexist.service
# Keep binderfs mount unit for clean on-demand restarts.
cat > /etc/systemd/system/dev-binderfs.mount <<'EOF'
[Unit]
Description=Android BinderFS
DefaultDependencies=no
After=local-fs.target
Before=waydroid-container.service

[Mount]
What=binder
Where=/dev/binderfs
Type=binder
Options=stats=global

[Install]
WantedBy=local-fs.target
EOF
systemctl daemon-reload
systemctl enable dev-binderfs.mount 2>/dev/null || true

# Allow desktop user to start/stop only waydroid-container.service without a TTY password prompt.
sudoers_file="/etc/sudoers.d/salami-waydroid"
cat > "$sudoers_file" <<EOF
${TARGET_USER} ALL=(root) NOPASSWD: /usr/bin/systemctl start waydroid-container.service, /usr/bin/systemctl stop waydroid-container.service
EOF
chmod 0440 "$sudoers_file"
visudo -cf "$sudoers_file"

echo "=== [5/7] Initialize Waydroid (${WAYDROID_TYPE}) ==="
if (( ! SKIP_INIT )); then
    if [[ ! -s /var/lib/waydroid/images/system.img || ! -s /var/lib/waydroid/images/vendor.img ]]; then
        waydroid init -s "$WAYDROID_TYPE"
    else
        echo "Waydroid images already present; skipping init."
    fi
fi

# Configure base properties: full-UI mode (not multi-window), applied before first container start.
# Smartphone DPI is supplied via GRID_UNIT_PX=28 (28*20 = 560 dpi -> 411dp at 1440px) in salami-waydroid.
if [[ -f /var/lib/waydroid/waydroid.cfg ]]; then
    python3 - /var/lib/waydroid/waydroid.cfg <<'PY'
import configparser, sys
p = sys.argv[1]
c = configparser.ConfigParser()
c.read(p)
c.setdefault("properties", {})
c["properties"]["persist.waydroid.multi_windows"] = "false"
with open(p, "w") as f:
    c.write(f)
PY
    waydroid upgrade -o
fi

echo "=== [6/7] Configure folder sharing & DPI policy (mode=${SHARE_MODE}) ==="
user_home=$(getent passwd "$TARGET_USER" | cut -d: -f6)
share_cfg="/etc/salami/waydroid-share.conf"
install -d -m 0755 /etc/salami
cat > "$share_cfg" <<EOF
TARGET_USER=$TARGET_USER
USER_HOME=$user_home
SHARE_MODE=$SHARE_MODE
WAYDROID_GRID_UNIT_PX=${WAYDROID_GRID_UNIT_PX:-28}
EOF

echo "=== [7/7] Install on-demand helper /usr/local/bin/salami-waydroid ==="
cat > /usr/local/bin/salami-waydroid <<'HELPER'
#!/usr/bin/env bash
# On-demand Waydroid lifecycle helper for PHB110 (full-UI mode, clean stop).
set -euo pipefail

cmd=${1:-status}
TARGET_USER="${SALAMI_USER:-salami}"
if [[ -f /etc/salami/waydroid-share.conf ]]; then
    # shellcheck disable=SC1091
    source /etc/salami/waydroid-share.conf
fi
USER_HOME="${USER_HOME:-/home/$TARGET_USER}"

as_root() {
    if [[ $EUID == 0 ]]; then "$@"; else sudo "$@"; fi
}

ensure_binderfs() {
    if mountpoint -q /dev/binderfs 2>/dev/null; then
        return 0
    fi
    if [[ $EUID == 0 ]]; then
        mkdir -p /dev/binderfs
        mount -t binder binder /dev/binderfs
    else
        echo "ERROR: /dev/binderfs is not mounted. Enable dev-binderfs.mount or mount as root." >&2
        return 1
    fi
}

apply_share_mounts() {
    # LXC share mounts are written during deploy (root). Skip privileged edits during non-root GUI taps.
    if [[ $EUID != 0 ]]; then
        return 0
    fi
    local lxc_dir="/var/lib/waydroid/lxc/waydroid"
    local lxc_nodes="${lxc_dir}/config_nodes"
    local lxc_cfg="${lxc_dir}/config"
    local share_inc="${lxc_dir}/config_salami_share"
    [[ -f "$lxc_cfg" ]] || return 0
    local begin_mark="# BEGIN salami-waydroid-share"
    local end_mark="# END salami-waydroid-share"
    if [[ -f "$lxc_nodes" ]]; then
        sed -i "/^${begin_mark}$/,/^${end_mark}$/d" "$lxc_nodes"
    fi
    if ! grep -Fq "lxc.include = ${share_inc}" "$lxc_cfg"; then
        sed -i "\|lxc.include = ${lxc_dir}/config_session|a lxc.include = ${share_inc}" "$lxc_cfg"
    fi
    local data_media="${USER_HOME}/.local/share/waydroid/data/media/0"
    local entries=""
    case "${SHARE_MODE:-personal}" in
        none) ;;
        downloads)
            mkdir -p "$USER_HOME/Downloads" "$data_media/Download"
            entries+="lxc.mount.entry = ${USER_HOME}/Downloads data/media/0/Download none rbind,create=dir 0 0"$'\n'
            ;;
        personal)
            for pair in "Downloads:Download" "Pictures:Pictures" "Documents:Documents" "Music:Music" "Videos:Movies"; do
                local src="${pair%%:*}" dst="${pair##*:}"
                [[ -d "$USER_HOME/$src" ]] || continue
                case "$src" in *immich*|*Immich*) continue ;; esac
                mkdir -p "${data_media}/${dst}"
                entries+="lxc.mount.entry = ${USER_HOME}/${src} data/media/0/${dst} none rbind,create=dir 0 0"$'\n'
            done
            ;;
    esac
    printf '%s\n%s%s\n' "$begin_mark" "$entries" "$end_mark" > "$share_inc"
}

ctl_service() {
    local action=$1
    if [[ $EUID == 0 ]]; then
        /usr/bin/systemctl "$action" waydroid-container.service
    else
        sudo -n /usr/bin/systemctl "$action" waydroid-container.service
    fi
}

case "$cmd" in
    start)
        ensure_binderfs
        apply_share_mounts
        ctl_service start
        # waydroid-net.sh runs salami-waydroid-docker-coexist.sh --once as root when waydroid0 comes up.
        if [[ $EUID == 0 ]]; then
            env COEXIST_WAIT_SECONDS=20 /usr/local/sbin/salami-waydroid-docker-coexist.sh || true
        fi
        grid_px="${WAYDROID_GRID_UNIT_PX:-28}"
        if [[ $EUID == 0 && -n "${SUDO_USER:-}" ]]; then
            exec sudo -u "$SUDO_USER" GRID_UNIT_PX="$grid_px" XDG_RUNTIME_DIR="/run/user/$(id -u "$SUDO_USER")" WAYLAND_DISPLAY="${WAYLAND_DISPLAY:-wayland-0}" waydroid show-full-ui
        else
            exec env GRID_UNIT_PX="$grid_px" waydroid show-full-ui
        fi
        ;;
    start-container)
        ensure_binderfs
        apply_share_mounts
        ctl_service start
        if [[ $EUID == 0 ]]; then
            env COEXIST_WAIT_SECONDS=20 /usr/local/sbin/salami-waydroid-docker-coexist.sh || true
        fi
        ;;
    stop)
        waydroid session stop 2>/dev/null || true
        ctl_service stop 2>/dev/null || true
        echo "Waydroid stopped."
        ;;
    status)
        echo "--- binderfs ---"
        mountpoint /dev/binderfs || true
        ls -la /dev/binderfs 2>/dev/null || true
        echo "--- service ---"
        systemctl is-active waydroid-container.service || true
        systemctl is-enabled waydroid-container.service || true
        echo "--- waydroid ---"
        waydroid status 2>/dev/null || true
        echo "--- waydroid0 ---"
        ip -4 addr show waydroid0 2>/dev/null || echo "waydroid0 not up"
        echo "--- DOCKER-USER ---"
        as_root iptables -S DOCKER-USER 2>/dev/null || true
        echo "--- gpu props ---"
        as_root grep -E 'ro\.hardware\.(egl|gralloc|vulkan)' /var/lib/waydroid/waydroid_base.prop /var/lib/waydroid/waydroid.prop 2>/dev/null || true
        ;;
    set-gpu)
        mode=${2:?Usage: salami-waydroid set-gpu mesa|swiftshader}
        prop=/var/lib/waydroid/waydroid.cfg
        case "$mode" in
            mesa)
                as_root python3 - "$prop" <<'PY'
import configparser, sys
p = sys.argv[1]
c = configparser.ConfigParser()
c.read(p)
c.setdefault("properties", {})
for k in ("ro.hardware.gralloc", "ro.hardware.egl", "ro.hardware.vulkan"):
    c["properties"].pop(k, None)
c["properties"]["ro.hardware.gralloc"] = "minigbm_gbm_mesa"
c["properties"]["ro.hardware.egl"] = "mesa"
with open(p, "w") as f:
    c.write(f)
PY
                ;;
            swiftshader)
                as_root python3 - "$prop" <<'PY'
import configparser, sys
p = sys.argv[1]
c = configparser.ConfigParser()
c.read(p)
c.setdefault("properties", {})
c["properties"]["ro.hardware.gralloc"] = "default"
c["properties"]["ro.hardware.egl"] = "swiftshader"
c["properties"].pop("ro.hardware.vulkan", None)
with open(p, "w") as f:
    c.write(f)
PY
                ;;
            *) echo "Unknown GPU mode: $mode (use mesa or swiftshader)" >&2; exit 2 ;;
        esac
        as_root waydroid upgrade -o
        echo "GPU mode set to '$mode'. Restart Waydroid to apply."
        ;;
    set-dpi)
        dpi=${2:?Usage: salami-waydroid set-dpi NUMBER (multiple of 20, e.g. 560 for OnePlus 11)}
        [[ $dpi =~ ^[1-9][0-9]{2}$ ]] || { echo "DPI must be a 3-digit integer (e.g. 480, 520, 560, 600)." >&2; exit 2; }
        grid_px=$(( (dpi + 10) / 20 ))
        actual_dpi=$(( grid_px * 20 ))
        share_cfg=/etc/salami/waydroid-share.conf
        if as_root grep -q '^WAYDROID_GRID_UNIT_PX=' "$share_cfg" 2>/dev/null; then
            as_root sed -i "s/^WAYDROID_GRID_UNIT_PX=.*/WAYDROID_GRID_UNIT_PX=${grid_px}/" "$share_cfg"
        else
            printf 'WAYDROID_GRID_UNIT_PX=%s\n' "$grid_px" | as_root tee -a "$share_cfg" >/dev/null
        fi
        echo "DPI set to '${actual_dpi}' (GRID_UNIT_PX=${grid_px}). Restart Waydroid to apply."
        ;;
    install-apk)
        apk=${2:?Usage: salami-waydroid install-apk /path/to/app.apk}
        waydroid app install "$apk"
        ;;
    *)
        echo "Usage: salami-waydroid {start|start-container|stop|status|set-gpu mesa|swiftshader|set-dpi NUM|install-apk FILE}" >&2
        exit 2
        ;;
esac
HELPER
chmod 0755 /usr/local/bin/salami-waydroid

# Verify held packages & dbus-daemon remain intact after install.
systemctl is-active --quiet dbus.service
if dpkg-query -W -f='${Status}\n' dbus-broker 2>/dev/null | grep -qx 'install ok installed'; then
    echo "ERROR: dbus-broker appeared after install!" >&2
    exit 1
fi
dpkg --audit

echo "WAYDROID_DEPLOY_OK (on-demand mode; run 'salami-waydroid start' to launch full UI)."
