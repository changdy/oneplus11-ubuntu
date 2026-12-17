#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
umask 077

if [[ $# != 4 ]]; then
    echo 'Usage: package-salami-ssc-proxy.sh NEW_OUTPUT_DIRECTORY PROXY_DEB PROXY_BINARY LIBSSC_DEB' >&2
    exit 2
fi

output=$(realpath -m -- "$1")
proxy_deb=$(realpath -e -- "$2")
proxy_binary=$(realpath -e -- "$3")
libssc_deb=$(realpath -e -- "$4")
project=$(cd -- "$(dirname -- "$0")/.." && pwd)
startup_patch=$project/patches/salami-ssc-proxy-startup.patch
accelerometer_rule=$project/config/81-salami-ssc-accelerometer.rules
defaults=$project/config/91-salami-display.gschema.override

if [[ -e $output || -L $output ]]; then
    echo 'Use a new SSC package output directory.' >&2
    exit 2
fi
if [[ $(dpkg-deb -f "$proxy_deb" Package) != iio-sensor-proxy ||
      $(dpkg-deb -f "$proxy_deb" Version) != 3.9-1 ||
      $(dpkg-deb -f "$proxy_deb" Architecture) != arm64 ||
      $(dpkg-deb -f "$libssc_deb" Package) != libssc2 ||
      $(dpkg-deb -f "$libssc_deb" Version) != 0.4.4-2.1 ||
      $(dpkg-deb -f "$libssc_deb" Architecture) != arm64 ]]; then
    echo 'Use the ARM64 proxy 3.9-1 and matching ARM64 libssc2 packages.' >&2
    exit 2
fi
header=$(readelf -h "$proxy_binary")
dependencies=$(readelf -d "$proxy_binary")
if [[ $header != *AArch64* || $dependencies != *'[libssc.so.2]'* ]]; then
    echo 'The rebuilt proxy must be an ARM64 binary linked to libssc.so.2.' >&2
    exit 2
fi

work=$(mktemp -d -- "$(dirname -- "$output")/.salami-ssc-package.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
pkg=$work/proxy
delivery=$work/artifacts
mkdir "$delivery"

dpkg-deb --raw-extract "$proxy_deb" "$pkg"
install -m 0755 "$proxy_binary" "$pkg/usr/libexec/iio-sensor-proxy"
install -m 0644 "$accelerometer_rule" "$pkg/usr/lib/udev/rules.d/"
install -Dm 0644 "$defaults" "$pkg/usr/share/glib-2.0/schemas/${defaults##*/}"

version=3.9-1+salami3
size=$(du -sk --exclude=DEBIAN "$pkg" | cut -f1)
sed -i -e "s/^Version:.*/Version: $version/" -e "s/^Installed-Size:.*/Installed-Size: $size/" \
    "$pkg/DEBIAN/control"
(
    cd "$pkg"
    find . -path './DEBIAN' -prune -o -type f -printf '%P\0' | sort -z | xargs -0 md5sum > DEBIAN/md5sums
)
dpkg-deb --root-owner-group --build "$pkg" "$delivery/iio-sensor-proxy_${version}_arm64.deb"
install -m 0644 "$libssc_deb" "$delivery/"

{
    printf 'upstream-proxy-deb-sha256=%s\n' "$(sha256sum "$proxy_deb" | cut -d' ' -f1)"
    printf 'rebuilt-proxy-sha256=%s\n' "$(sha256sum "$proxy_binary" | cut -d' ' -f1)"
    printf 'startup-patch-sha256=%s\n' "$(sha256sum "$startup_patch" | cut -d' ' -f1)"
    printf 'accelerometer-rule-sha256=%s\n' "$(sha256sum "$accelerometer_rule" | cut -d' ' -f1)"
    printf 'phosh-defaults-sha256=%s\n' "$(sha256sum "$defaults" | cut -d' ' -f1)"
} > "$delivery/SOURCES.txt"
(cd "$delivery" && sha256sum -- *.deb SOURCES.txt > SHA256SUMS)
mv -T --no-clobber "$delivery" "$output"
test ! -e "$delivery"
printf 'SSC proxy packages written to %s\n' "$output"
