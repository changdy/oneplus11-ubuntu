#!/usr/bin/env bash
# Stage the tested package into a new, offline Phosh tree, never the host.
set -euo pipefail
if [[ $# != 3 ]]; then
    echo "Usage: $0 PHOSH_ROOTFS PACKAGE_DIR OUTPUT_MANIFEST" >&2
    exit 2
fi
root=$(realpath -e -- "$1")
dir=$(realpath -e -- "$2")
manifest=$(realpath -m -- "$3")
[[ "$root" != / && ! "$root" -ef / && -f "$root/etc/salami-phosh-release" ]]
[[ ! -e "$root/run/systemd/system" && ! -e "$manifest" ]]
version=1.25.95-1ubuntu1
deb=modemmanager_${version}+salami1_arm64.deb
current=$(chroot "$root" dpkg-query -W -f='${Version}' modemmanager)
if [[ "$current" != "$version" ]]; then
    echo "Expected modemmanager $version, found $current. Refusing to replace it." >&2
    exit 1
fi
echo "ce1c22f8225d22c1305d02aea93e157c212dcc8b91c03aad59d7e0b22739625b  $root/usr/sbin/ModemManager" | sha256sum -c -
tmp=$(mktemp -d "$root/tmp/salami-mm.XXXXXXXX")
trap 'rm -f -- "$tmp/$deb"; rmdir -- "$tmp"' EXIT
install -m 644 "$dir/$deb" "$tmp/$deb"
cd "$tmp"
digest=$(sha256sum "$deb")
grep -Fxq "$digest" "$dir/SHA256SUMS"
[[ $(dpkg-deb -f "$deb" Package) == modemmanager ]]
[[ $(dpkg-deb -f "$deb" Version) == "$version+salami1" ]]
[[ $(dpkg-deb -f "$deb" Architecture) == arm64 ]]
chroot "$root" dpkg -i "${tmp#"$root"}/$deb"
[[ $(chroot "$root" dpkg-query -W -f='${Version}' modemmanager) == "$version+salami1" ]]
printf '%s\n' "$digest" > "$manifest"
