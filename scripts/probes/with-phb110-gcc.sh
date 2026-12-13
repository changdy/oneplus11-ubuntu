#!/usr/bin/env bash
# Run an offline PHB110 build or probe with the compiler packages used by
# the verified base. Private mounts only. Never change the installed packages.
set -euo pipefail
if (( EUID != 0 || $# == 0 )); then
    echo "Usage as Linux root: bash scripts/probes/with-phb110-gcc.sh COMMAND [ARG ...]" >&2
    exit 2
fi
pin=$(mktemp -d /tmp/phb110-gcc.XXXXXXXX)
trap 'rmdir -- "$pin"' EXIT
unshare --mount --propagation private bash -euo pipefail -s -- "$pin" "$@" <<'PIN'
pin=$1
shift
mount -t tmpfs -o mode=0700,size=400M,nodev,nosuid tmpfs "$pin"
(
    cd /var/cache/apt/archives
    while read -r digest package; do
        printf '%s  %s\n' "$digest" "$package" | sha256sum --strict --quiet -c -
        dpkg-deb -x "$package" "$pin"
    done <<'SUMS'
154d549389d13010bc0ef2e89c7870e22c4193afa69335f8e57c5fc891e75578  gcc-13-aarch64-linux-gnu_13.3.0-6ubuntu2~24.04.1cross1_amd64.deb
6aafe2a7820e497263d871519326dc3e5bcecc0583cc49852c05abda8c1d2e55  cpp-13-aarch64-linux-gnu_13.3.0-6ubuntu2~24.04.1cross1_amd64.deb
a134b0319a82d14581b3a14820d2832af4ec9778ed8b9b4ddaeecfb0555ec325  gcc-13-x86-64-linux-gnu_13.3.0-6ubuntu2~24.04.1_amd64.deb
2ca48bf0c2d6465bc39322899715a85d934b4d7442dd5586a7bebbe3ce0f806b  cpp-13-x86-64-linux-gnu_13.3.0-6ubuntu2~24.04.1_amd64.deb
cd689db2691edaa10f37329307292796bb599e722e0505c79e14caaa1fe9a93a  libgcc-13-dev_13.3.0-6ubuntu2~24.04.1_amd64.deb
eda9d79e18170fd46ee0ed62aa391f52bfe8c1a336d53162f2e1c0a675af548f  libgcc-13-dev-arm64-cross_13.3.0-6ubuntu2~24.04.1cross1_all.deb
SUMS
)
for file in /usr/bin/{aarch64,x86_64}-linux-gnu-{gcc,cpp}-13 \
            /usr/{lib,libexec}/gcc-cross/aarch64-linux-gnu/13 \
            /usr/{lib,libexec}/gcc/x86_64-linux-gnu/13; do
    mount --bind "$pin$file" "$file"
    mount -o remount,bind,ro "$file"
done
for cc in gcc aarch64-linux-gnu-gcc; do
    "$cc" --version | sed -n '1p' | grep -F '13.3.0-6ubuntu2~24.04.1)'
done
exec "$@"
PIN
