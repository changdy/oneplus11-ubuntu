#!/usr/bin/env bash
# Deploy the Salami unified network, sharing, VNC, and discovery suite onto a running Ubuntu 26.04 ARM64 device.
# Uses --no-install-recommends and refuses forbidden packages (dbus-broker, GNOME desktop).
set -euo pipefail

project=$(cd -- "$(dirname -- "$0")/.." && pwd)
[[ $EUID == 0 ]] || { echo "Run as root." >&2; exit 1; }
grep -Fxq 'VERSION_CODENAME=resolute' /etc/os-release
[[ $(dpkg --print-architecture) == arm64 ]]

mapfile -t pkgs < <(awk '!/^#/ && NF {print $1}' "$project/config/phosh-net-suite-packages.txt")

# Guard against pulling dbus-broker or downgrading pinned libraries.
DEBIAN_FRONTEND=noninteractive apt-get update -o Acquire::Retries=3
sim=$(DEBIAN_FRONTEND=noninteractive apt-get install -s --no-install-recommends "${pkgs[@]}")
if printf '%s\n' "$sim" | grep -Eq '^Inst (dbus-broker|ubuntu-desktop|gnome-shell|gdm3|gdm) '; then
    echo "Refusing install: simulation pulls forbidden package." >&2
    printf '%s\n' "$sim" | grep -E '^Inst (dbus-broker|ubuntu-desktop|gnome-shell|gdm3|gdm) ' >&2
    exit 1
fi
if printf '%s\n' "$sim" | grep -Eq '^Remv (dbus-daemon|libcamera0\.7|libavcodec62) '; then
    echo "Refusing install: simulation removes protected package." >&2
    printf '%s\n' "$sim" | grep -E '^Remv (dbus-daemon|libcamera0\.7|libavcodec62) ' >&2
    exit 1
fi

DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${pkgs[@]}"
dpkg --audit
apt-get check

# Re-check dbus-broker stays absent
if dpkg-query -W -f='${db:Status-Abbrev}\n' dbus-broker 2>/dev/null | grep -q '^ii'; then
    echo "ERROR: dbus-broker became installed!" >&2
    exit 1
fi

bash "$project/scripts/stage-salami-net-suite.sh" /
/usr/local/sbin/salami-net-init.sh
/usr/local/sbin/salami-svc status
