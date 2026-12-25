#!/usr/bin/env bash
# Exercise the packaged proxy and stock Phosh with libssc's QRTR emulator.
set -euo pipefail
if [[ ${1:-} != --private ]]; then
    exec unshare --mount --propagation private bash "$0" --private "$@"
fi
shift
if (( $# != 4 )); then
    echo "Usage: $0 PHOSH_WORK PROXY_PACKAGES TEST_DEBS NEW_OUTPUT" >&2
    exit 2
fi
base=$(realpath -e "$1")
packages=$(realpath -e "$2")
debs=$(realpath -e "$3")
scratch=$(realpath -m "$4")
here=$(cd "$(dirname "$0")" && pwd)
source "$here/phosh-test-disk.sh"
phosh_test_root
(cd "$packages" && sha256sum --strict -c SHA256SUMS)
(cd "$debs" && sha256sum --strict -c - <<'SHA'
78d644f5b0bd63dcecf6ed2df977f6c25733a0dbf7f6cca42e407bdf2c65fc33  libssc-tests_0.4.4-2.1_arm64.deb
ac230718fab9118e3587ee194d240598d5ebb413a32ad3ba75b11587fa502529  python3-protobuf_3.21.12-17_arm64.deb
SHA
)
for pkg in "$packages"/{iio-sensor-proxy_3.9-1+salami3,libssc2_0.4.4-2.1}_arm64.deb \
           "$debs"/{libssc-tests_0.4.4-2.1,python3-protobuf_3.21.12-17}_arm64.deb; do
    dpkg-deb -x "$pkg" root
done
qemu-aarch64-static -L root root/usr/bin/glib-compile-schemas --strict root/usr/share/glib-2.0/schemas
sed -i "/^        print('SSC DATA', data)$/d" root/usr/lib/python3/dist-packages/ssc_server/ssc.py
install -Dm644 "$here/../../config/90-salami-ssc-display.conf" \
    "$units/iio-sensor-proxy.service.d/90-salami-ssc-display.conf"
mkdir module
cp "$here/ssc-display/fixture.c" module/
echo 'obj-m := fixture.o' > module/Makefile
make -s -C "$base/kernel-build/source" O="$base/kernel-build" M="$scratch/module" ARCH=arm64 \
    CROSS_COMPILE=aarch64-linux-gnu- LOCALVERSION= modules
install -m644 module/fixture.ko "$here/ssc-display/verify.py" "$fixture/"
install -m644 "$here/ssc-display/check.sh" "$fixture/check"
phosh_test_disk
phosh_test_boot phosh-display
grep -a 'SSC display' phosh-display.log
grep -aq 'SSC display PASS' phosh-display.log
