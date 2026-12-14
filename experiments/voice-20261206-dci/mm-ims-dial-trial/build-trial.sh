#!/usr/bin/env bash
set -euo pipefail

native=/opt/salami-build/modemmanager-candidate.cvDQPUYT/root
target=/opt/salami-build/modemmanager-arm64.SL7FvmLb/root
project=$(cd -- "$(dirname -- "$0")/../../.." && pwd)
files=$project/build/voice-20261206-dci/mm-ims-dial-trial
previous=$project/build/voice-20261205/modemmanager-qmi-primary-slot.patch
out=$(mktemp -d /opt/salami-build/mm-salami-ims-dial.XXXXXXXX)
printf '%s\n' "$out" > "$files/work-wsl-dir.txt"

cp -a "$native/source" "$out/source"
if patch -R -p1 -d "$out/source" --batch --dry-run < "$previous" >/dev/null; then
    patch -R -p1 -d "$out/source" --batch < "$previous"
else
    patch -p1 -d "$out/source" --batch --dry-run < "$previous" >/dev/null
fi
grep -Fq "version: '1.25.95'" "$out/source/meson.build"
python3 "$files/apply-trial.py" "$out/source" "$out/modemmanager-salami-ims-dial.patch"
install -m 644 "$files/test-mm-salami-dial.c" "$out/test-mm-salami-dial.c"

unshare --mount --propagation private bash -s -- "$native" "$target" "$out" <<'MOUNT'
set -euo pipefail
native=$1
target=$2
out=$3
mount --bind "$target" "$native/arm64"
mount -o remount,bind,ro "$native/arm64"
mount --bind "$out" "$native/tmp"
chroot "$native" bash -s <<'BUILD'
set -euo pipefail
cd /tmp
cc -Wall -Wextra -Werror -I source/src test-mm-salami-dial.c -o test-native $(pkg-config --cflags --libs qmi-glib)
./test-native

export PKG_CONFIG_SYSROOT_DIR=/arm64
export PKG_CONFIG_LIBDIR=/arm64/usr/lib/aarch64-linux-gnu/pkgconfig:/arm64/usr/share/pkgconfig
aarch64-linux-gnu-gcc --sysroot=/arm64 -Wl,-rpath-link,/arm64/usr/lib/aarch64-linux-gnu -Wall -Wextra -Werror \
    -I source/src test-mm-salami-dial.c -o test-arm64 $(pkg-config --cflags --libs qmi-glib)
unset PKG_CONFIG_SYSROOT_DIR PKG_CONFIG_LIBDIR

meson setup /tmp/build /tmp/source --cross-file=/salami-aarch64.ini \
    --buildtype=release --prefix=/usr --libdir=lib/aarch64-linux-gnu \
    --sysconfdir=/etc -Ddbus_policy_dir=/usr/share/dbus-1/system.d \
    -Dudevdir=/usr/lib/udev -Dintrospection=false -Dman=false -Dtests=false \
    -Dbash_completion=false -Dpolkit=permissive
meson compile -C /tmp/build -j 8 ModemManager
aarch64-linux-gnu-strip --strip-unneeded -o /tmp/ModemManager /tmp/build/src/ModemManager
patchelf --remove-rpath /tmp/ModemManager
BUILD
MOUNT

qemu-aarch64-static -L "$target" "$out/test-arm64"
qemu-aarch64-static -L "$target" \
    -E "LD_LIBRARY_PATH=$out/build/libmm-glib:$target/usr/lib/aarch64-linux-gnu" "$out/ModemManager" --version
readelf -h "$out/ModemManager" | sed -n '/Class:/p; /Machine:/p'
(cd "$out"; sha256sum ModemManager modemmanager-salami-ims-dial.patch > SHA256SUMS; sha256sum -c SHA256SUMS)
for file in ModemManager modemmanager-salami-ims-dial.patch SHA256SUMS; do
    install -m 644 "$out/$file" "$files/$file"
done
printf 'ARM64 IMS dial trial verified offline: %s\n' "$out"
