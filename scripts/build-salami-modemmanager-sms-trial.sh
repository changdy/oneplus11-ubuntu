#!/usr/bin/env bash
# Build the ARM64 daemon for the temporary IMS receive and reconnect trial.
set -euo pipefail
umask 077

if [[ $# != 3 ]]; then
    printf 'Usage: %s VERIFIED_UBUNTU_DSC MESON_ARM64_CROSS_FILE NEW_OUTPUT\n' "$0" >&2
    exit 2
fi

repo=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
dsc=$(realpath -e -- "$1")
cross_file=$(realpath -e -- "$2")
out=$(realpath -m -- "$3")
version=1.25.95-1ubuntu1
grep -Fxq 'Source: modemmanager' "$dsc"
grep -Fxq "Version: $version" "$dsc"
mkdir -- "$out"

dpkg-source -x "$dsc" "$out/source"
for patch in modemmanager-netlink-lifetime.patch modemmanager-wms-ims-ack.patch; do
    install -m 600 -- "$repo/patches/$patch" "$out/$patch"
    patch --directory="$out/source" --strip=1 --batch --forward --fuzz=0 < "$out/$patch"
done

meson setup "$out/build" "$out/source" --cross-file "$cross_file" \
    --prefix=/usr --libdir=lib/aarch64-linux-gnu --sysconfdir=/etc --buildtype=release \
    -Ddbus_policy_dir=/usr/share/dbus-1/system.d -Dudevdir=/usr/lib/udev \
    -Dsystemdsystemunitdir=/usr/lib/systemd/system -Dpolkit=permissive \
    -Dintrospection=false -Dman=false -Dtests=false -Dexamples=false -Dbash_completion=false \
    "-Ddist_version=\"$version-salami-sms-trial\""
meson compile -C "$out/build" src/ModemManager

install -m 700 -- "$out/build/src/ModemManager" "$out/ModemManager"
aarch64-linux-gnu-strip --strip-unneeded "$out/ModemManager"
install -m 700 -- "$repo/scripts/probe-salami-wms-ims-ack-runtime.sh" "$out/runner"
sha256sum -- "$dsc" "$cross_file" > "$out/BUILD-INPUTS.sha256"
(
    cd -- "$out"
    sha256sum ModemManager runner modemmanager-*.patch > SHA256SUMS
    sha256sum --check SHA256SUMS
)
