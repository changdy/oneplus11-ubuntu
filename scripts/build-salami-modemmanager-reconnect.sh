#!/usr/bin/env bash
# Rebuild just the daemon. Keep the Ubuntu package's plugins and maintainer scripts.
set -euo pipefail
umask 022
if [[ $# != 4 ]]; then
    echo "Usage: $0 UBUNTU_SOURCE_DIR STOCK_ARM64_DEB MESON_ARM64_CROSS_FILE NEW_OUTPUT" >&2
    exit 2
fi
repo=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
src=$(realpath -e -- "$1")
stock=$(realpath -e -- "$2")
cross=$(realpath -e -- "$3")
out=$(realpath -m -- "$4")
base=1.25.95-1ubuntu1
version=$base+salami1
fix=$repo/patches/modemmanager-netlink-lifetime.patch
gnss=${SALAMI_MM_GNSS:-0}
[[ $gnss == 0 || $gnss == 1 ]]
if [[ $gnss == 1 ]]; then
    version=$base+salami3
    gnss_fix=$repo/patches/modemmanager-salami-gnss.patch
    helper=$repo/scripts/salami-gnss.py
fi

# The resolute main Sources and binary-arm64 Packages entries, checked against InRelease.
(
    cd "$src"
    sha256sum -c --strict <<'SUMS'
8e4500427923b9f653303c74df2e25e420e6698ee4ae339f43496ff946bccfd0  modemmanager_1.25.95-1ubuntu1.dsc
4d93ffd677b4c9f7f773197a77bfe2cc40f3a6fea94409f91ffd51dd7c20c64d  modemmanager_1.25.95.orig.tar.xz
d046a4a059a08ee25310a725aec60a35e06c8c03884ef44a79bd7a9eb57a8e2d  modemmanager_1.25.95-1ubuntu1.debian.tar.xz
SUMS
)
printf '%s  %s\n' 67c05be7e5b78585d04f24807a902445b2287821001c0cfc2919c25e932614d0 "$stock" \
    af29d8a834bf537371e5ec0958762383b458042a8a5dad16fc24512f64c0a69b "$fix" | sha256sum -c --strict
mkdir -- "$out"
cd "$out"
dpkg-source --no-check -x "$src/modemmanager_$base.dsc" source
patch -d source -p1 --batch --forward --fuzz=0 < "$fix"
if [[ $gnss == 1 ]]; then
    patch -d source -p1 --batch --forward --fuzz=0 < "$gnss_fix"
fi
export DEB_HOST_ARCH=arm64 DEB_BUILD_MAINT_OPTIONS=hardening=+all
export CFLAGS="$(dpkg-buildflags --get CFLAGS) -ffile-prefix-map=$out=."
export CPPFLAGS="$(dpkg-buildflags --get CPPFLAGS)"
export LDFLAGS="$(dpkg-buildflags --get LDFLAGS)"
meson setup build source --cross-file "$cross" --prefix=/usr --libdir=lib/aarch64-linux-gnu \
    --sysconfdir=/etc --buildtype=release -Db_pie=true \
    -Ddbus_policy_dir=/usr/share/dbus-1/system.d -Dudevdir=/usr/lib/udev \
    -Dsystemdsystemunitdir=/usr/lib/systemd/system -Dpolkit=permissive \
    -Dintrospection=false -Dman=false -Dtests=true -Dexamples=false -Dbash_completion=false \
    "-Ddist_version=\"$version\""
meson compile -C build -j "${JOBS:-6}" src/ModemManager
for feature in QMI QRTR MBIM UDEV POLKIT SYSTEMD_JOURNAL SUSPEND_RESUME; do
    grep -qx "#define WITH_$feature" build/config.h
done
dpkg-deb -R "$stock" package
install -m 755 build/src/ModemManager package/usr/sbin/ModemManager
# A standalone target retains Meson's build-tree RUNPATH until installation.
patchelf --remove-rpath package/usr/sbin/ModemManager
aarch64-linux-gnu-strip --strip-unneeded package/usr/sbin/ModemManager
sed -i "s/^Version: .*/Version: $version/" package/DEBIAN/control
if [[ $gnss == 1 ]]; then
    install -Dm755 "$helper" package/usr/lib/salami/gnss
    sed -i '/^Depends: /s/$/, python3, qrtr-tools/' package/DEBIAN/control
    (cd package && md5sum usr/lib/salami/gnss >> DEBIAN/md5sums)
fi
(
    cd package
    md5=$(md5sum usr/sbin/ModemManager | cut -d' ' -f1)
    sed -i "s|^[a-f0-9]*  usr/sbin/ModemManager$|$md5  usr/sbin/ModemManager|" DEBIAN/md5sums
    grep -Fxq "$md5  usr/sbin/ModemManager" DEBIAN/md5sums
    md5sum --quiet --strict -c DEBIAN/md5sums
)
fixed=modemmanager_${version}_arm64.deb
# Original package build time. Normalize generated files and archive headers.
SOURCE_DATE_EPOCH=1797207229 dpkg-deb --root-owner-group --build package "$fixed"
[[ $(dpkg-deb -f "$fixed" Version) == "$version" ]]
sha256sum "$fixed" package/usr/sbin/ModemManager > SHA256SUMS
sha256sum "$stock" "$cross" "$fix" "$repo/scripts/build-salami-modemmanager-reconnect.sh" > BUILD-INPUTS.sha256
if [[ $gnss == 1 ]]; then
    sha256sum "$gnss_fix" "$helper" >> BUILD-INPUTS.sha256
    sha256sum package/usr/lib/salami/gnss >> SHA256SUMS
fi
cat SHA256SUMS
