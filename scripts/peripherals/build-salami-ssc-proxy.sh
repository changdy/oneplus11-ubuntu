#!/usr/bin/env bash
# Rebuild the SSC-enabled proxy against the same Ubuntu libraries used by Phosh.
set -euo pipefail
if (( $# != 4 )); then
    echo "Usage: $0 DEBIAN_INPUTS ARM64_GLIB_DEV_ROOT ARM64_PHOSH_ROOT NEW_OUTPUT" >&2
    exit 2
fi
repo=$(cd "$(dirname "$0")/../.." && pwd)
inputs=$(realpath -e "$1")
glib=$(realpath -e "$2")/usr
root=$(realpath -e "$3")
out=$(realpath -m "$4")
mkdir "$out"
cd "$inputs"
sha256sum --strict -c - <<'SHA' | tee "$out/inputs.log"
19a4ae99b1b8af603fc789841025f9747bf445418d69ec7389e75adb6c8186bf  iio-sensor-proxy_3.9.orig.tar.bz2
a72d111ca58c22dd7f2b71ed20001425fc180a5581df8c07c0420aaaeba61415  iio-sensor-proxy_3.9-1_arm64.deb
a05d3fb33323183b847e9264f57485b278fbc42f9854119edfdcd20db1b589d0  libssc2_0.4.4-2.1_arm64.deb
41bfba7c56076b6189f25d174d101fbfacb46c16e2a31a5de74b4b8400c60d4a  libssc-dev_0.4.4-2.1_arm64.deb
710462c633245d99f391a767e0da6f95bf8fbd9808e98fb8ef7c82412990eaa0  libpolkit-gobject-1-dev_128-1_arm64.deb
e6415cf6b1bc6be46761372cf2690821a8bb7ff8a61439493cbec4269b68faa9  libgudev-1.0-dev_238-7+b2_arm64.deb
SHA
proxy=$inputs/iio-sensor-proxy_3.9-1_arm64.deb
ssc=$inputs/libssc2_0.4.4-2.1_arm64.deb
for package in "$ssc" libssc-dev_0.4.4-2.1_arm64.deb libpolkit-gobject-1-dev_128-1_arm64.deb \
        libgudev-1.0-dev_238-7+b2_arm64.deb; do
    dpkg-deb -x "$package" "$out/deps"
done
tar -xf iio-sensor-proxy_3.9.orig.tar.bz2 -C "$out"
cd "$out/iio-sensor-proxy-3.9"
patch -p1 --batch --fuzz=0 < "$repo/patches/salami-ssc-proxy-startup.patch"
printf '#define VERSION "3.9"\n#define HAS_LIBSSC "1"\n' > config.h
for ext in c h; do
    glib-compile-resources --sourcedir=src --generate --c-name=iio_sensor_proxy \
        --target="iio-sensor-proxy-resources.$ext" src/iio-sensor-proxy.gresource.xml
done
# Only the two sources lists for the daemon in the pinned 3.9 release.
mapfile -t sources < <(sed -n "/^sources = \[/,/^executable(/s/^ *'\([^']*\.c\)',/src\/\1/p" src/meson.build)
include=$out/deps/usr/include
lib=lib/aarch64-linux-gnu
aarch64-linux-gnu-gcc -O2 -Wall -Werror=implicit-function-declaration -D_GNU_SOURCE=1 \
    -I. -I"$glib/include/glib-2.0" -I"$glib/$lib/glib-2.0/include" \
    -I"$include/gudev-1.0" -I"$include/polkit-1" -I"$include/libssc" \
    "${sources[@]}" iio-sensor-proxy-resources.c -L"$out/deps/usr/$lib" -L"$root/usr/$lib" \
    -Wl,-rpath-link,"$root/usr/$lib" -l:libgudev-1.0.so.0 -l:libpolkit-gobject-1.so.0 \
    -l:libssc.so.2 -l:libgio-2.0.so.0 -l:libgobject-2.0.so.0 -l:libglib-2.0.so.0 \
    -l:libc.so.6 -lm -o "$out/iio-sensor-proxy"
qemu-aarch64-static -L "$root" -E LD_LIBRARY_PATH="$out/deps/usr/$lib" \
    "$out/iio-sensor-proxy" --help >/dev/null
bash "$repo/scripts/package-salami-ssc-proxy.sh" "$out/packages" "$proxy" "$out/iio-sensor-proxy" "$ssc"
(cd "$out/packages" && sha256sum --strict -c SHA256SUMS)
