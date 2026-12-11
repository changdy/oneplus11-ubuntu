#!/usr/bin/env bash
# Stream the installed Salami Ubuntu filesystem to an encrypted backup on the host.
set -euo pipefail

if (( EUID != 0 || $# != 0 )); then
    echo 'Run as root on the installed PHB110; stdout is a zstd-compressed tar stream.' >&2
    exit 2
fi

model=$(tr -d '\0' </sys/firmware/devicetree/base/model)
root_source=$(findmnt -n -o SOURCE /)
if [[ $model != 'OnePlus 11 (salami)' || $(findmnt -n -o FSTYPE /) != ext4 ||
      ! -s /etc/salami-userdata-build || ! -b /dev/disk/by-partlabel/userdata ||
      $(readlink -f -- "$root_source") != "$(readlink -f /dev/disk/by-partlabel/userdata)" ]]; then
    echo 'Expected installed Salami Ubuntu on the userdata partition.' >&2
    exit 1
fi

boot_id=$(</proc/sys/kernel/random/boot_id)
package_db=$(sha256sum /var/lib/dpkg/status)
cd /
exclude=(
    --exclude='./var/cache/*' --exclude='./var/log/*' --exclude='./var/tmp/*'
    --exclude='./var/lib/docker/*' --exclude='./var/lib/containerd/*'
    --exclude='./var/lib/apt/lists/*' --exclude='./var/lib/systemd/coredump/*'
    --exclude='./var/lib/salami/antigravity-repair-20261210/boot_a-20261205-backup.img'
    --exclude='./home/*/.cache/*' --exclude='./home/*/.local/share/Trash/*'
    --exclude='./root/.cache/*' --exclude='./tmp/*'
)
tar --create --sparse --one-file-system --numeric-owner --acls --xattrs --xattrs-include='*' "${exclude[@]}" --file=- . |
    zstd -q -3 -c

if [[ $(</proc/sys/kernel/random/boot_id) != "$boot_id" ||
      $(sha256sum /var/lib/dpkg/status) != "$package_db" ]]; then
    echo 'The phone rebooted or its package database changed during capture. Discard this archive.' >&2
    exit 1
fi
