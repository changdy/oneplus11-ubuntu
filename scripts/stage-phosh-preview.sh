#!/usr/bin/env bash
# Install verified Phosh/Phoc preview packages into a staged ARM64 root.
set -euo pipefail

if [[ $# != 3 ]]; then
    echo "Usage: $0 ARM64_STAGING_ROOT PACKAGE_DIR OUTPUT_MANIFEST" >&2
    exit 2
fi

root=$(realpath -e -- "$1")
dir=$(realpath -e -- "$2")
manifest=$(realpath -m -- "$3")
base=0.54.0-1
version=$base+salami.preview1
files=(
    "phosh_${version}_arm64.deb"
    "phosh-common_${version}_all.deb"
    "phoc_${version}_arm64.deb"
)

[[ $root != / && -f $root/etc/salami-phosh-release ]]
[[ ! -e $manifest ]]
[[ $(chroot "$root" dpkg --print-architecture) == arm64 ]]
for package in phosh phosh-common phoc; do
    [[ $(chroot "$root" dpkg-query -W -f '${Version}' "$package") == "$base" ]]
done

for file in "${files[@]}"; do
    [[ -f $dir/$file && ! -L $dir/$file ]]
    expected=$(awk -v name="$file" '$2 == name { print $1 }' "$dir/SHA256SUMS")
    [[ $expected =~ ^[0-9a-f]{64}$ ]]
    printf '%s  %s\n' "$expected" "$dir/$file" | sha256sum --check --strict
done
[[ $(dpkg-deb -f "$dir/${files[0]}" Package) == phosh ]]
[[ $(dpkg-deb -f "$dir/${files[0]}" Version) == "$version" ]]
[[ $(dpkg-deb -f "$dir/${files[0]}" Architecture) == arm64 ]]
[[ $(dpkg-deb -f "$dir/${files[1]}" Package) == phosh-common ]]
[[ $(dpkg-deb -f "$dir/${files[1]}" Version) == "$version" ]]
[[ $(dpkg-deb -f "$dir/${files[1]}" Architecture) == all ]]
[[ $(dpkg-deb -f "$dir/${files[2]}" Package) == phoc ]]
[[ $(dpkg-deb -f "$dir/${files[2]}" Version) == "$version" ]]
[[ $(dpkg-deb -f "$dir/${files[2]}" Architecture) == arm64 ]]

tmp=$(mktemp -d -- "$root/tmp/salami-phosh-preview.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
in_tmp=${tmp#"$root"}
for file in "${files[@]}"; do
    install -m 644 -- "$dir/$file" "$tmp/$file"
done

chroot "$root" env DEBIAN_FRONTEND=noninteractive \
    dpkg --force-confdef --force-confold -i \
    "$in_tmp/${files[0]}" "$in_tmp/${files[1]}" "$in_tmp/${files[2]}"

for package in phosh phosh-common phoc; do
    [[ $(chroot "$root" dpkg-query -W -f '${Version}' "$package") == "$version" ]]
done
audit=$(chroot "$root" dpkg --audit || true)
if [[ -n $audit ]]; then
    printf '%s\n' "$audit" >&2
    exit 1
fi
grep -aFq 'Using renderer DRM node for offscreen thumbnails' "$root/usr/bin/phoc"
grep -aFq 'Failed to allocate %dx%d thumbnail buffer' "$root/usr/bin/phoc"

for file in "${files[@]}"; do
    expected=$(awk -v name="$file" '$2 == name { print $1 }' "$dir/SHA256SUMS")
    printf '%s  %s\n' "$expected" "$file"
done > "$manifest"
