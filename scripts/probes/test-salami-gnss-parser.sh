#!/usr/bin/env bash
# Reproduce the offline parser test without feeding any data to the phone.
set -euo pipefail
if [[ $# != 4 ]]; then
    echo "Usage: $0 GEOCLUE_2.7.2_TARBALL ARM64_SYSROOT PHOSH_ROOTFS NEW_OUTPUT" >&2
    exit 2
fi
archive=$(realpath -e -- "$1")
sys=$(realpath -e -- "$2")
root=$(realpath -e -- "$3")
d=$(realpath -m -- "$4")
p=$(cd -- "$(dirname -- "$0")/../.." && pwd)
mkdir -- "$d"
printf '%s  %s\n' 01d24a44a036769049411899ae83c9a86f73d272cca3df6af5a03bfac32456d2 "$archive" | sha256sum -c --strict -
tar -xf "$archive" -C "$d" --strip-components=2 geoclue-2.7.2/src/gclue-{location,nmea-utils}.{h,c}
lib="$sys/usr/lib/aarch64-linux-gnu"
export PKG_CONFIG_SYSROOT_DIR="$sys" PKG_CONFIG_LIBDIR="$lib/pkgconfig:$sys/usr/share/pkgconfig"
aarch64-linux-gnu-gcc --sysroot="$sys" -Wall -O2 -I"$d" "$p/scripts/probes/test-salami-gnss-parser.c" "$d"/gclue-{location,nmea-utils}.c -o "$d/check" $(pkg-config --cflags --libs gio-2.0) -lm -L"$lib" -Wl,-rpath-link="$lib" -Wl,-rpath-link="$root/usr/lib/aarch64-linux-gnu" "$root/usr/lib/aarch64-linux-gnu/libmm-glib.so.0"
python3 -B - "$p" <<'PY' | qemu-aarch64-static -L "$root" "$d/check" 2>&1 | tee "$d/parser.log"
import sys,runpy
t=runpy.run_path(sys.argv[1]+'/scripts/probes/test-salami-gnss.py')
f=t['report']()
for status in [1,0,1]:
    f[1]=bytes([status,0,0,0])
    print(*t['gps'].nmea(f,1704067200)[1:],sep='\n')
PY
