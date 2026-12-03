#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 3 ]]; then
    echo 'Usage: archive-device-backups.sh BACKUP_DIRECTORY AGE_IDENTITY NEW_ARCHIVE_DIRECTORY' >&2
    exit 2
fi

project=$(cd -- "$(dirname -- "$0")/.." && pwd)
source_dir=$(realpath -e -- "$1")
identity=$(realpath -e -- "$2")
destination=$(realpath -m -- "$3")
[[ -d $source_dir && -f $identity && ! -e $destination ]]
case "$identity" in
    "$project"/*) echo 'Keep the decryption key outside the repository.' >&2; exit 2 ;;
esac
case "$destination/" in
    "$source_dir/"*) echo 'Store the archive outside the source backups.' >&2; exit 2 ;;
esac

mapfile -d '' backup_dirs < <(find "$source_dir" -mindepth 1 -maxdepth 1 -type d -printf '%f\0' | sort -z)
if (( ${#backup_dirs[@]} == 0 )); then
    echo 'No backup directories found.' >&2
    exit 1
fi
for backup_dir in "${backup_dirs[@]}"; do
    (cd -- "$source_dir/$backup_dir" && sha256sum --quiet -c SHA256SUMS)
done

recipient=$(age-keygen -y "$identity")
parent=$(dirname -- "$destination")
mkdir -p -- "$parent"
staging=$(mktemp -d "$parent/.backup-staging.XXXXXX")
trap 'rm -rf -- "$staging"' EXIT
tar --sort=name -C "$source_dir" -cf - -- "${backup_dirs[@]}" |
    zstd -q -T4 -6 |
    age -r "$recipient" |
    split -b 48MiB -d -a 3 - "$staging/stock.tar.zst.age."

# Authenticate and compare the entire archive assembled from the final parts.
(
    cd -- "$staging"
    sha256sum stock.tar.zst.age.[0-9][0-9][0-9] > SHA256SUMS
    sha256sum -c SHA256SUMS
    cat stock.tar.zst.age.[0-9][0-9][0-9] |
        age -d -i "$identity" |
        zstd -q -d |
        tar -C "$source_dir" -df -
)
mv -T -- "$staging" "$destination"
printf 'Verified encrypted backup: %s\n' "$destination"
