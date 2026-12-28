#!/usr/bin/env bash
# Deploy Incus 6.0 LTS (Zabbly) on an Ubuntu 26.04 (resolute) ARM64 OnePlus 11 (PHB110).
# Safe and idempotent: uses --no-install-recommends, refuses forbidden desktop/dbus-broker
# installs and refuses removing or upgrading any held package in config/salami-held-packages.txt.
# Does not generate, print, or commit client certificates or private keys.
set -euo pipefail

project=$(cd -- "$(dirname -- "$0")/.." && pwd)
cfg=$project/config/salami-incus
held_file=$project/config/salami-held-packages.txt
salami_user="${SALAMI_USER:-salami}"

ZABBLY_KEY_URL="${ZABBLY_KEY_URL:-https://pkgs.zabbly.com/key.asc}"
ZABBLY_KEY_PATH="/etc/apt/keyrings/zabbly.asc"
ZABBLY_REPO_URL="${ZABBLY_REPO_URL:-https://pkgs.zabbly.com/incus/lts-6.0}"
ZABBLY_SUITE="${ZABBLY_SUITE:-resolute}"
ZABBLY_SOURCES_PATH="/etc/apt/sources.list.d/zabbly-incus-lts-6.0.sources"

INCUS_BRIDGE="${INCUS_BRIDGE:-incusbr0}"
INCUS_SUBNET="${INCUS_SUBNET:-10.118.0.1/24}"
INCUS_POOL="${INCUS_POOL:-default}"
INCUS_HTTPS_ADDR="${INCUS_HTTPS_ADDR:-[::]:8443}"

[[ $EUID == 0 ]] || { echo "Run as root." >&2; exit 1; }
grep -Fxq 'VERSION_CODENAME=resolute' /etc/os-release || {
    echo "Expected Ubuntu resolute (/etc/os-release)." >&2
    exit 1
}
[[ $(dpkg --print-architecture) == arm64 ]] || {
    echo "Expected arm64 architecture." >&2
    exit 1
}

install -d -m 0755 /etc/apt/keyrings /etc/apt/sources.list.d /usr/local/sbin /etc/sysctl.d

# 1. Configure Zabbly Incus 6.0 LTS repository (DEB822).
if [[ ! -s $ZABBLY_KEY_PATH ]]; then
    tmp_key=$(mktemp)
    trap 'rm -f "$tmp_key"' EXIT
    curl -fsSL "$ZABBLY_KEY_URL" -o "$tmp_key"
    install -m 0644 "$tmp_key" "$ZABBLY_KEY_PATH"
    rm -f "$tmp_key"
    trap - EXIT
fi

if command -v gpg >/dev/null 2>&1; then
    echo "Zabbly GPG key fingerprint(s):"
    gpg --show-keys --with-colons "$ZABBLY_KEY_PATH" 2>/dev/null \
        | awk -F: '$1 == "fpr" { print "  " $10 }'
fi

cat > "$ZABBLY_SOURCES_PATH" <<EOF
Enabled: yes
Types: deb
URIs: ${ZABBLY_REPO_URL}
Suites: ${ZABBLY_SUITE}
Components: main
Architectures: arm64
Signed-By: ${ZABBLY_KEY_PATH}
EOF
chmod 0644 "$ZABBLY_SOURCES_PATH"

DEBIAN_FRONTEND=noninteractive apt-get update -o Acquire::Retries=3

# 2. Select Incus package set.
# Note: Zabbly's incus-ui-canonical depends on incus (which bundles QEMU/OVMF internally
# without pulling distro qemu-system-arm/swtpm/virtiofsd).
if [[ -n ${INCUS_PACKAGES:-} ]]; then
    # shellcheck disable=SC2206
    pkgs=($INCUS_PACKAGES)
else
    pkgs=(incus)
    if apt-cache policy incus-base 2>/dev/null | awk '/Candidate:/ { print $2 }' | grep -qvE '^(|\(none\))$'; then
        pkgs+=(incus-base)
    fi
    pkgs+=(
        incus-client
        incus-ui-canonical
        dnsmasq-base
        uidmap
        lxcfs
        apparmor
        squashfs-tools
        attr
        xz-utils
    )
fi

echo "Simulating installation of: ${pkgs[*]}"
sim=$(DEBIAN_FRONTEND=noninteractive apt-get install -s --no-install-recommends "${pkgs[@]}")

if printf '%s\n' "$sim" | grep -Eq '^Inst (dbus-broker|ubuntu-desktop|gnome-shell|gdm3|gdm) '; then
    echo "Refusing install: simulation pulls forbidden package." >&2
    printf '%s\n' "$sim" | grep -E '^Inst (dbus-broker|ubuntu-desktop|gnome-shell|gdm3|gdm) ' >&2
    exit 1
fi

protected_pkgs=(dbus-daemon)
if [[ -f $held_file ]]; then
    while IFS= read -r line; do
        line=${line%%#*}
        line=$(printf '%s' "$line" | tr -d '[:space:]')
        [[ -n $line ]] && protected_pkgs+=("$line")
    done < "$held_file"
fi
while IFS= read -r hp; do
    [[ -n $hp ]] && protected_pkgs+=("$hp")
done < <(apt-mark showhold 2>/dev/null || true)

mapfile -t protected_pkgs < <(printf '%s\n' "${protected_pkgs[@]}" | sort -u)
escaped_re=$(printf '%s\n' "${protected_pkgs[@]}" | sed 's/[][(){}.^$+*?|\\]/\\&/g' | paste -sd'|' -)

if printf '%s\n' "$sim" | grep -Eq "^Remv (${escaped_re}) "; then
    echo "Refusing install: simulation removes dbus-daemon or a held package." >&2
    printf '%s\n' "$sim" | grep -E "^Remv (${escaped_re}) " >&2
    exit 1
fi
if printf '%s\n' "$sim" | grep -Eq "^Inst (${escaped_re}) "; then
    echo "Refusing install: simulation modifies/upgrades dbus-daemon or a held package." >&2
    printf '%s\n' "$sim" | grep -E "^Inst (${escaped_re}) " >&2
    exit 1
fi

DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${pkgs[@]}"
dpkg --audit
apt-get check

if dpkg-query -W -f='${db:Status-Abbrev}\n' dbus-broker 2>/dev/null | grep -q '^ii'; then
    echo "ERROR: dbus-broker became installed!" >&2
    exit 1
fi

# 3. Host tuning: subordinate IDs, incus-admin membership, sysctl, coexistence helper.
ensure_subid_entry() {
    local file="$1"
    local entry="root:1000000:1000000000"
    touch "$file"
    if ! grep -Fxq "$entry" "$file"; then
        printf '%s\n' "$entry" >> "$file"
    fi
}
ensure_subid_entry /etc/subuid
ensure_subid_entry /etc/subgid

if id "$salami_user" >/dev/null 2>&1 && getent group incus-admin >/dev/null 2>&1; then
    usermod -aG incus-admin "$salami_user"
fi

install -m 0644 "$cfg/90-salami-incus.conf" /etc/sysctl.d/90-salami-incus.conf
sysctl --system >/dev/null

install -m 0755 "$project/scripts/salami-incus-docker-coexist.sh" /usr/local/sbin/salami-incus-docker-coexist.sh
install -m 0644 "$cfg/salami-incus-docker-coexist.service" /etc/systemd/system/salami-incus-docker-coexist.service
systemctl daemon-reload

# Enable and start Incus services before preseed init.
# Zabbly ships incus-lxcfs.service (/opt/incus/bin/lxcfs /var/lib/incus-lxcfs), separate from Ubuntu lxcfs.service.
lxcfs_unit="lxcfs.service"
if systemctl list-unit-files incus-lxcfs.service >/dev/null 2>&1; then
    lxcfs_unit="incus-lxcfs.service"
fi
systemctl enable --now incus.socket incus.service
if systemctl list-unit-files "$lxcfs_unit" >/dev/null 2>&1; then
    systemctl enable --now "$lxcfs_unit"
fi

# 4. Initialize Incus non-interactively (idempotent).
if ! incus storage show "$INCUS_POOL" </dev/null >/dev/null 2>&1 || ! incus network show "$INCUS_BRIDGE" </dev/null >/dev/null 2>&1; then
    incus admin init --preseed <<EOF
config:
  core.https_address: "${INCUS_HTTPS_ADDR}"
networks:
- config:
    ipv4.address: ${INCUS_SUBNET}
    ipv4.nat: "true"
    ipv6.address: none
  description: "Incus managed bridge for PHB110"
  name: ${INCUS_BRIDGE}
  type: bridge
  project: default
storage_pools:
- config: {}
  description: "Default dir storage pool on userdata ext4"
  name: ${INCUS_POOL}
  driver: dir
profiles:
- config: {}
  description: Default Incus profile
  devices:
    eth0:
      name: eth0
      network: ${INCUS_BRIDGE}
      type: nic
    root:
      path: /
      pool: ${INCUS_POOL}
      type: disk
  name: default
projects: []
EOF
else
    current_addr=$(incus config get core.https_address </dev/null 2>/dev/null || true)
    if [[ $current_addr != "$INCUS_HTTPS_ADDR" ]]; then
        incus config set core.https_address "$INCUS_HTTPS_ADDR" </dev/null
    fi
fi

# 5. Enable Docker + Incus bridge coexistence rules.
systemctl enable --now salami-incus-docker-coexist.service

# 6. Verify salami_net_guard blocks port 8443 on cellular interfaces.
if command -v nft >/dev/null 2>&1; then
    guard=$(nft list table inet salami_net_guard 2>/dev/null || true)
    if [[ -z $guard ]]; then
        echo "WARNING: nft table 'inet salami_net_guard' is not loaded." >&2
    elif ! printf '%s\n' "$guard" | grep -Eq 'tcp dport .*8443.*drop' \
        || ! printf '%s\n' "$guard" | grep -Eq 'udp dport .*8443.*drop'; then
        echo "WARNING: 'inet salami_net_guard' does not show TCP/UDP 8443 drop rules for cellular interfaces!" >&2
    else
        echo "Verified: inet salami_net_guard drops TCP/UDP 8443 on cellular interfaces."
    fi
else
    echo "WARNING: nft command not found; could not verify salami_net_guard." >&2
fi

# 7. Print summary status (no secrets/certs).
echo "=== Incus Deployment Summary ==="
incus version || true
incus storage list || true
incus network list || true
echo "core.https_address: $(incus config get core.https_address 2>/dev/null || echo unknown)"
systemctl --no-pager --plain is-active incus.service incus.socket "$lxcfs_unit" salami-incus-docker-coexist.service || true
iptables -S DOCKER-USER 2>/dev/null || true
