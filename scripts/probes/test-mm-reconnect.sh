#!/usr/bin/env bash
# Test the exact ARM64 object linked into the patched daemon, with Ubuntu runtime libraries.
set -euo pipefail
if [[ $# != 4 ]]; then
    echo "Usage: $0 BUILD_OUTPUT STOCK_ARM64_DEB ARM64_SYSROOT PHOSH_ROOTFS" >&2
    exit 2
fi
here=$(cd -- "$(dirname -- "$0")" && pwd -P)
out=$(realpath -e -- "$1")
stock=$(realpath -e -- "$2")
sys=$(realpath -e -- "$3")
root=$(realpath -e -- "$4")
cd "$out"
sha256sum -c --strict SHA256SUMS
tmp=$(mktemp -d "$out/test.XXXXXXXX")
dpkg-deb -R "$stock" "$tmp/original"
version=1.25.95-1ubuntu1+salami1
if [[ -x package/usr/lib/salami/gnss ]]; then version=1.25.95-1ubuntu1+salami3; fi
dpkg-deb -R "modemmanager_${version}_arm64.deb" "$tmp/fixed"
daemon=usr/sbin/ModemManager
cmp "$tmp/original/$daemon" "$root/$daemon"
cmp "$tmp/fixed/$daemon" "package/$daemon"
for kind in original fixed; do
    aarch64-linux-gnu-nm -D --defined-only "$tmp/$kind/$daemon" | awk '{print $3}' | sort > "$tmp/$kind.exports"
    aarch64-linux-gnu-readelf -d "$tmp/$kind/$daemon" > "$tmp/$kind.dynamic"
    awk '/NEEDED/ {print $NF}' "$tmp/$kind.dynamic" | sort > "$tmp/$kind.needed"
done
diff -u "$tmp"/{original,fixed}.exports
diff -u "$tmp"/{original,fixed}.needed
grep -q 'Flags: NOW PIE' "$tmp/fixed.dynamic"
if grep -E 'RPATH|RUNPATH' "$tmp/fixed.dynamic"; then exit 1; fi
(
    cd "$tmp/fixed"
    md5sum --quiet -c --strict DEBIAN/md5sums
    # Check the opt-in GNSS helper, then compare all other files with Ubuntu.
    if [[ $version == *+salami3 ]]; then
        cmp "$here/../salami-gnss.py" usr/lib/salami/gnss
        test -x usr/lib/salami/gnss
        rm usr/lib/salami/gnss
        rmdir usr/lib/salami
        sed -i '/^Depends: /s/, python3, qrtr-tools$//' DEBIAN/control
    fi
    grep -Fxq "Version: $version" DEBIAN/control
    sed -i 's/^Version: .*/Version: 1.25.95-1ubuntu1/' DEBIAN/control
    cp ../original/DEBIAN/md5sums DEBIAN/
    cp "../original/$daemon" "$daemon"
    diff --no-dereference -qr ../original .
)
for feature in QMI QRTR MBIM UDEV POLKIT; do grep -qx "#define WITH_$feature" build/config.h; done
export PKG_CONFIG_SYSROOT_DIR="$sys"
lib=$sys/usr/lib/aarch64-linux-gnu
export PKG_CONFIG_LIBDIR="$lib/pkgconfig:$sys/usr/share/pkgconfig"
unset PKG_CONFIG_PATH
read -ra flags <<< "$(pkg-config --cflags gio-2.0)"
read -ra libs <<< "$(pkg-config --libs gio-2.0 qmi-glib mbim-glib libsystemd)"
for probe in test-mm-netlink-lifetime-smoke test-mm-rmnet-reconnect; do
    aarch64-linux-gnu-gcc --sysroot="$sys" -O2 -Wall -Werror -Isource/src "${flags[@]}" \
        "$here/$probe.c" build/src/libport.a.p/mm-netlink.c.o \
        build/src/libhelpers.a.p/mm-log{,-object}.c.o -Lbuild/libmm-glib -lmm-glib \
        -L"$lib" -Wl,-rpath-link="$lib" "${libs[@]}" -o "$tmp/$probe"
done
run=(qemu-aarch64-static -L "$root" -E "LD_LIBRARY_PATH=$root/usr/lib/aarch64-linux-gnu")
"${run[@]}" "package/$daemon" --version | grep -F "$version"
timeout 60 "${run[@]}" "$tmp/test-mm-netlink-lifetime-smoke" --repeat
install -m 755 "$tmp/test-mm-netlink-lifetime-smoke" "$out/test-netlink"
install -m 755 "$tmp/test-mm-rmnet-reconnect" "$out/test-rmnet"
