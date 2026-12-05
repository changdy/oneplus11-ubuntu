#!/usr/bin/env bash
set -euo pipefail

if (( $# < 2 || $# > 3 )); then
    echo 'Usage: collect-phosh-journal.sh MOUNTED_PHOSH_ROOT NEW_OUTPUT_DIRECTORY [BOOT_ID]' >&2
    exit 2
fi

root=$(realpath -e -- "$1")
output=$(realpath -m -- "$2")
case "$output" in
    "$root"|"$root/"*) echo 'Save the report outside the source mount.' >&2; exit 2 ;;
esac

if ! mount_options=$(findmnt --mountpoint "$root" --noheadings --output FSTYPE,VFS-OPTIONS,FS-OPTIONS); then
    echo 'Pass the mount point of the Phosh partition.' >&2
    exit 2
fi
read -r filesystem vfs_options fs_options <<< "$mount_options"
if [[ $filesystem != ext4 || ,$vfs_options, != *,ro,* ||
      ( ,$fs_options, != *,noload,* && ,$fs_options, != *,norecovery,* ) ]]; then
    echo 'Mount the verified Phosh ext4 partition with ro,noload before collecting logs.' >&2
    exit 2
fi

release=$root/etc/salami-phosh-release
if [[ ! -s $release || -L $release || ! -f $root/etc/machine-id || -L $root/etc/machine-id ]]; then
    echo 'The source needs the Phosh release marker and a machine ID from a completed journal setup.' >&2
    exit 2
fi
machine_id=$(<"$root/etc/machine-id")
if [[ ! $machine_id =~ ^[0-9a-f]{32}$ ]]; then
    echo 'The Phosh disk has no initialized machine ID.' >&2
    exit 2
fi
if ! journal=$(realpath -e -- "$root/var/log/journal/$machine_id") || [[ $journal != "$root/"* ]]; then
    echo 'The Phosh disk has no persistent journal directory for its machine ID.' >&2
    exit 2
fi

export LC_ALL=C
reader=(journalctl --directory="$journal" --no-pager --quiet)
boots=$("${reader[@]}" --list-boots)
boot_id=${3:-$(awk '$1 == 0 { print $2 }' <<< "$boots")}
if [[ ! $boot_id =~ ^[0-9a-f]{32}$ ]] ||
    ! awk -v boot="$boot_id" '$2 == boot { found = 1 } END { exit !found }' <<< "$boots"; then
    echo 'Choose a boot ID listed in the Phosh journal.' >&2
    printf '%s\n' "$boots" >&2
    exit 2
fi

umask 077
mkdir -- "$output"
cp -- "$release" "$output/salami-phosh-release"
printf '%s\n' "$boots" > "$output/boots.txt"
printf '%s\n' "$boot_id" > "$output/boot-id.txt"
(
    cd "$root"
    for image in boot/boot.img-*-salami-*; do
        [[ -f $image && ! -L $image ]] || continue
        sha256sum -- "$image"
    done
) > "$output/boot-images.sha256"
reader+=(--boot="$boot_id" --output=short-monotonic)
"${reader[@]}" _TRANSPORT=kernel > "$output/kernel.txt"
"${reader[@]}" --unit=systemd-journald.service --unit=systemd-journal-flush.service \
    --unit=systemd-udevd.service --unit=greetd.service --unit=salami-import-gpu-firmware.service \
    --unit=NetworkManager.service --unit=bluetooth.service --unit=ModemManager.service \
    --unit=upower.service --unit=systemd-suspend.service > "$output/services.txt"
printf 'Collected Phosh boot %s in %s\n' "$boot_id" "$output"
