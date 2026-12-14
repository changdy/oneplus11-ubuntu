#!/usr/bin/env bash
set -euo pipefail

artifacts=$(cd -- "$(dirname -- "$0")" && pwd)
build_name=$1
[[ "$build_name" =~ ^chatty-timeout-arm64\.[A-Za-z0-9]{8}$ ]]
workspace="/opt/salami-build/$build_name"
root="$workspace/root"
output="$artifacts/$build_name"
binary="$workspace/test-package/usr/bin/chatty"
package=chatty_0.8.9-2+salami1_arm64.deb

cd "$output"
exec > >(tee "$output/candidate-verification.log") 2>&1
cmp "$root/work/$package" "$package"
dpkg-deb -f "$package" Package Version Architecture
[[ $(dpkg-deb -f "$package" Architecture) == arm64 ]]
[[ $(dpkg-deb -f "$package" Version) == 0.8.9-2+salami1 ]]
install -d "$workspace/test-package"
dpkg-deb -x "$package" "$workspace/test-package"
readelf -h "$binary" | sed -n '/Class:/p; /Machine:/p'
python3 "$artifacts/check-chatty-timeout-disassembly.py" "$binary"
dpkg-query --admindir="$root/var/lib/dpkg" -W -f='${binary:Package}\t${Version}\n' \
    > build-packages.tsv
sha256sum "$artifacts/chatty_0.8.9.orig.tar.xz" "$artifacts/chatty_0.8.9-2.debian.tar.xz" \
    > SOURCE-SHA256SUMS
cp -- "$binary" chatty-arm64
sha256sum chatty-arm64 > EXECUTABLE-SHA256SUMS
sha256sum -c EXECUTABLE-SHA256SUMS
sha256sum "$package" chatty-mm-wait-on-modem.patch chatty-staging-for-dh-install.patch > SHA256SUMS
sha256sum -c SHA256SUMS
if [[ -f RUNTIME-PREVIEW-SHA256SUMS ]]; then
    sha256sum -c RUNTIME-PREVIEW-SHA256SUMS
    cmp "$binary" runtime-preview-chatty-arm64
    printf 'Packaged ELF matches the phone runtime preview byte for byte.\n'
fi

# Run against the ARM64 root's fonts and keyboard data on a private virtual display.
binfmt=/proc/sys/fs/binfmt_misc/qemu-aarch64
registered_binfmt=false
cleanup() {
    if [[ -n ${test_dir:-} ]]; then
        rm -f -- "$test_dir/chatty"
        rmdir -- "$test_dir"
    fi
    if "$registered_binfmt" && [[ -e "$binfmt" ]]; then
        printf '%s\n' -1 > "$binfmt"
    fi
}
trap cleanup EXIT
if [[ ! -e "$binfmt" ]]; then
    cat /usr/lib/binfmt.d/qemu-aarch64.conf > /proc/sys/fs/binfmt_misc/register
    registered_binfmt=true
fi
grep -qx enabled "$binfmt"
grep -q '^flags: .*F' "$binfmt"
test_dir=$(mktemp -d "$root/tmp/chatty-package-verify.XXXXXXXX")
runtime_dir="/tmp/${test_dir##*/}"
install -m 0755 "$binary" "$test_dir/chatty"
ulimit -c 0
env -u WAYLAND_DISPLAY GDK_BACKEND=x11 GSK_RENDERER=cairo GTK_A11Y=none TMPDIR=/tmp \
    chroot "$root" /usr/bin/xvfb-run -a -s '-nolisten tcp' \
    /usr/bin/dbus-run-session -- "$runtime_dir/chatty" --version
