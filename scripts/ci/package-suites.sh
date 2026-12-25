#!/usr/bin/env bash
# Package reusable, secret-free user-space configs and deployment scripts into a tar.gz + SHA256SUMS.
set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 ]]; then
    echo "Usage: $0 OUTPUT_DIR [VERSION_LABEL]" >&2
    exit 2
fi

project=$(cd -- "$(dirname -- "$0")/../.." && pwd)
out_dir=$(realpath -m -- "$1")
raw_version=${2:-$(git -C "$project" rev-parse --short=12 HEAD)}
# Keep filename characters safe across filesystems and releases.
version=$(printf '%s' "$raw_version" | tr -c 'A-Za-z0-9._+-' '-')
version=${version#-}
version=${version%-}
[[ -n $version ]] || version=dev

commit=$(git -C "$project" rev-parse HEAD)
archive_name="salami-suites-${version}.tar.gz"
root_dir="salami-suites-${version}"

stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT
dest="$stage/$root_dir"
mkdir -p -- "$dest" "$out_dir"

copy_item() {
    local rel=$1
    local src="$project/$rel"
    [[ -e $src ]] || { echo "Missing required suite path: $rel" >&2; exit 1; }
    local parent
    parent=$(dirname -- "$rel")
    mkdir -p -- "$dest/$parent"
    cp -a -- "$src" "$dest/$rel"
}

items=(
    config/salami-net-suite
    scripts/salami-net-suite
    scripts/stage-salami-net-suite.sh
    scripts/deploy-salami-net-suite.sh
    config/salami-immich
    scripts/peripherals/deploy-salami-immich.sh
    config/salami-npu
    scripts/peripherals/install-salami-npu.sh
    scripts/peripherals/salami-cdsp-npu.sh
    config/salami-camera
    scripts/peripherals/calibrate-phb110-eeprom.py
    scripts/peripherals/refresh-wireplumber-cameras.sh
    config/phosh-apps.txt
    config/salami-phosh-apps.gschema.override
    scripts/install-phosh-apps.sh
    scripts/install-server-tools.sh
    scripts/keep-wifi-on-screen-off.sh
    scripts/salami-gnss.py
)

for item in "${items[@]}"; do
    copy_item "$item"
done

shopt -s nullglob
mozilla_files=("$project"/config/mozilla-*)
shopt -u nullglob
if [[ ${#mozilla_files[@]} == 0 ]]; then
    echo "Missing config/mozilla-* files" >&2
    exit 1
fi
for f in "${mozilla_files[@]}"; do
    copy_item "config/$(basename -- "$f")"
done

# Strip caches, bytecode, and any live secret/env files defensively.
find "$dest" -type d -name '__pycache__' -exec rm -rf -- {} +
find "$dest" -type f \( -name '*.pyc' -o -name '*.pyo' -o -name '.env' -o -name '*.agekey' -o -name '*.password*' \) -delete

# Refuse to ship unexpected private env files.
if [[ -e $dest/config/salami-immich/.env ]]; then
    echo "Refusing to package live config/salami-immich/.env" >&2
    exit 1
fi

cat > "$dest/README.txt" <<EOF
OnePlus 11 (PHB110 / Salami) Ubuntu 26.04 User-Space Suites
===========================================================
Version : ${version}
Commit  : ${commit}

Contents:
  - config/salami-net-suite/, scripts/salami-net-suite/,
    scripts/stage-salami-net-suite.sh, scripts/deploy-salami-net-suite.sh
      LAN file sharing (SMB/NFS/WebDAV), mDNS/WS-Discovery, VNC, nftables guard.
  - config/salami-immich/ (.env.example only), scripts/peripherals/deploy-salami-immich.sh
      Immich photo server deployment & hardware-accelerated transcoding helpers.
  - config/salami-npu/, scripts/peripherals/install-salami-npu.sh,
    scripts/peripherals/salami-cdsp-npu.sh
      Native Hexagon v73 CDSP/NPU runtime & Immich ML acceleration configs.
  - config/salami-camera/, scripts/peripherals/calibrate-phb110-eeprom.py,
    scripts/peripherals/refresh-wireplumber-cameras.sh
      Camera WirePlumber/udev/Snapshot configs and per-device calibration helpers.
  - config/phosh-apps.txt, config/mozilla-*, config/salami-phosh-apps.gschema.override,
    scripts/install-phosh-apps.sh, scripts/install-server-tools.sh,
    scripts/keep-wifi-on-screen-off.sh, scripts/salami-gnss.py
      Daily apps, server tooling, Wi-Fi keepalive, and GNSS assisted helper.

Security Notes:
  - No passwords, private keys, live .env files, device identifiers, or
    proprietary Android/modem/ADSP firmware are included in this archive.
  - Deployment scripts generate fresh random local credentials on the target
    device under /etc/salami/secrets/ or /srv/immich/.env.
EOF

tar --sort=name -czf "$out_dir/$archive_name" -C "$stage" "$root_dir"

(
    cd -- "$out_dir"
    sha256sum -- "$archive_name" > SHA256SUMS
    sha256sum --strict -c SHA256SUMS
)

tar -tzf "$out_dir/$archive_name" >/dev/null
echo "Packaged suite archive: $out_dir/$archive_name"
