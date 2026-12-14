#!/usr/bin/env bash
set -euo pipefail

artifacts=$(cd -- "$(dirname -- "$0")" && pwd)
base=/opt/salami-build/modemmanager-arm64.SL7FvmLb/root
orig=chatty_0.8.9.orig.tar.xz
debian=chatty_0.8.9-2.debian.tar.xz
patchfile=chatty-mm-wait-on-modem.patch
packaging_patch=chatty-staging-for-dh-install.patch
version=0.8.9-2+salami1

printf '%s  %s\n' f85c0f7d81941881641fb08528793be5 "$artifacts/$orig" \
    a8cd9951c5688d5937c7ada8838c2dbd "$artifacts/$debian" | md5sum --check --status
test -s "$artifacts/$patchfile"
test -s "$artifacts/$packaging_patch"
test -r "$base/etc/os-release"
grep -q '^VERSION_ID="26.04"' "$base/etc/os-release"

workspace=$(mktemp -d /opt/salami-build/chatty-timeout-arm64.XXXXXXXX)
root="$workspace/root"
output="$artifacts/$(basename "$workspace")"
mkdir -p "$root" "$output"
printf '%s\n' "$workspace" > "$output/linux-build-dir.txt"
exec > >(tee "$output/build.log") 2>&1

printf 'Isolated source and package output: %s\n' "$output"
tar -C "$base" --exclude='./source' --exclude='./candidate-arm64' --exclude='./delivery' \
    --exclude='./tmp/*' --exclude='./var/cache/apt/archives/*.deb' -cf - . \
    | tar -C "$root" -xf -
install -d "$root/work"
install -d -m 1777 "$root/tmp"
install -m 0644 /etc/ssl/certs/ca-certificates.crt "$root/tmp/salami-build-ca.pem"
install -m 0644 "$artifacts/$orig" "$root/work/$orig"
tar -C "$root/work" -xf "$artifacts/$orig"
tar -C "$root/work/chatty-0.8.9" -xf "$artifacts/$debian"
patch -d "$root/work/chatty-0.8.9" -p1 < "$artifacts/$packaging_patch"
install -m 0644 "$artifacts/$patchfile" "$root/work/chatty-0.8.9/debian/patches/$patchfile"
printf '%s\n' "$patchfile" >> "$root/work/chatty-0.8.9/debian/patches/series"
{
    printf 'chatty (%s) resolute; urgency=medium\n\n' "$version"
    printf '  * Use the ModemManager daemon deadline for SMS sends.\n\n'
    printf ' -- Salami local build <builder@localhost>  %s\n\n' "$(date -R)"
    cat "$root/work/chatty-0.8.9/debian/changelog"
} > "$root/work/chatty-0.8.9/debian/changelog.salami"
mv -- "$root/work/chatty-0.8.9/debian/changelog.salami" "$root/work/chatty-0.8.9/debian/changelog"
service_policy=$(mktemp "$root/usr/sbin/.salami-policy.XXXXXXXX")
printf '#!/bin/sh\nexit 101\n' > "$service_policy"
chmod 0755 "$service_policy"
mv -- "$service_policy" "$root/usr/sbin/policy-rc.d"

binfmt=/proc/sys/fs/binfmt_misc/qemu-aarch64
if [[ ! -e "$binfmt" ]]; then
    test -w /proc/sys/fs/binfmt_misc/register
    test -s /usr/lib/binfmt.d/qemu-aarch64.conf
    cat /usr/lib/binfmt.d/qemu-aarch64.conf > /proc/sys/fs/binfmt_misc/register
    trap 'if [[ -e "$binfmt" ]]; then printf "%s\n" -1 > "$binfmt"; fi' EXIT
fi
grep -qx enabled "$binfmt"
grep -q '^flags: .*F' "$binfmt"

chroot "$root" /bin/bash -ec '
    export LC_ALL=C.UTF-8 DEBIAN_FRONTEND=noninteractive
    export DEB_BUILD_OPTIONS="nocheck parallel=6" DEB_BUILD_PROFILES=nocheck
    test "$(dpkg --print-architecture)" = arm64
    apt=(apt-get -o Acquire::https::CAInfo=/tmp/salami-build-ca.pem -o Acquire::Retries=1 -o Acquire::Languages=none)
    cd /work/chatty-0.8.9
    "${apt[@]}" update --error-on=any
    "${apt[@]}" -y --no-install-recommends build-dep ./
    dpkg-checkbuilddeps
    dpkg-buildpackage -us -uc -b -j6
'

package="chatty_${version}_arm64.deb"
test -s "$root/work/$package"
cp "$root/work/$package" "$artifacts/$patchfile" "$artifacts/$packaging_patch" "$output/"
bash "$artifacts/verify-built-chatty-timeout.sh" "${workspace##*/}"
