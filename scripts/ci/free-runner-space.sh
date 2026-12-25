#!/usr/bin/env bash
# Ensure GitHub Actions runners have enough free disk space for Phosh image builds.
set -euo pipefail

min_free_gib=${1:-32}
if [[ ! $min_free_gib =~ ^[1-9][0-9]{0,4}$ ]]; then
    echo "MIN_FREE_GIB must be a positive integer, got: $min_free_gib" >&2
    exit 2
fi

check_path=${GITHUB_WORKSPACE:-$PWD}
avail_gib() {
    local bytes
    bytes=$(df -B1 --output=avail -- "$check_path" | tail -n 1)
    echo $((bytes / 1024 ** 3))
}

before=$(avail_gib)
echo "Disk space before check (${check_path}): ${before} GiB free (target >= ${min_free_gib} GiB)"
df -h "$check_path"

if (( before >= min_free_gib )); then
    exit 0
fi

if [[ ${GITHUB_ACTIONS:-false} != true ]]; then
    echo "Not running on GitHub Actions; skipping runner cleanup." >&2
    exit 1
fi

echo "Freeing preinstalled toolchains unused by this build..."
sudo rm -rf /usr/share/dotnet /opt/ghc /usr/local/lib/android /usr/local/.ghcup || true
sudo apt-get clean || true

after=$(avail_gib)
echo "Disk space after cleanup (${check_path}): ${after} GiB free"
df -h "$check_path"

if (( after < min_free_gib )); then
    echo "Warning: still only ${after} GiB free (< ${min_free_gib} GiB)" >&2
fi
