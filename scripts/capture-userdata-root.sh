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
# tar --one-file-system still follows overmounted regular files, including
# the MM pair and the optional voice overlay. Do not unmount the live view.
unshare --mount --propagation private bash -euo pipefail -s -- / <<'CAPTURE'
view=$(mktemp -d /run/salami-backup.XXXXXXXX)
trap 'rmdir "$view"' EXIT
mount --bind "$1" "$view"
trap 'cd /; umount "$view"; rmdir "$view"' EXIT
mount -o remount,bind,ro "$view"
[[ $(findmnt -n -R -o TARGET --mountpoint "$view") == "$view" ]]
cd "$view"
if [[ -d /run/salami-boot-modules ]]; then
    drivers=usr/lib/modules/7.3.5-salami-phosh-adsp-rpmh-trial/kernel/drivers
    sha256sum --strict --quiet -c - >&2 <<SUMS
2042adce8b33e9831b08307df9dec287179497aa7a54f575d6bf374c5ec41eda  $drivers/gpu/drm/msm/msm.ko
74696e0d25f17466517da183bd96b29c14a9ce78480843b8b7d4462647693116  $drivers/media/platform/qcom/iris/qcom-iris.ko
SUMS
fi
if [[ -f /run/salami-voice-ready ]]; then
    # The kernel notes are not stored on userdata. Validate every disk file
    # against the on-disk package, including during a one-boot voice trial.
    grep -v '  sys/kernel/notes$' usr/lib/salami/voice/stock.sha256 |
        sha256sum --strict --quiet -c - >&2
fi
exclude=(
    --exclude='./run/*' --exclude='./dev/*' --exclude='./sys/*' --exclude='./proc/*'
    --exclude='./var/cache/*' --exclude='./var/log/*' --exclude='./var/tmp/*'
    --exclude='./var/lib/docker/*' --exclude='./var/lib/containerd/*'
    --exclude='./var/lib/apt/lists/*' --exclude='./var/lib/systemd/coredump/*'
    --exclude='./var/lib/salami/antigravity-repair-20261210/boot_a-20261205-backup.img'
    --exclude='./home/*/.cache/*' --exclude='./home/*/.local/share/Trash/*'
    --exclude='./root/.cache/*' --exclude='./tmp/*'
)
tar --create --sparse --one-file-system --numeric-owner --acls --xattrs --xattrs-include='*' "${exclude[@]}" --file=- . |
    zstd -q -3 -c
CAPTURE

if [[ $(</proc/sys/kernel/random/boot_id) != "$boot_id" ||
      $(sha256sum /var/lib/dpkg/status) != "$package_db" ]]; then
    echo 'The phone rebooted or its package database changed during capture. Discard this archive.' >&2
    exit 1
fi
