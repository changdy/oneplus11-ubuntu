#!/usr/bin/env bash
# Build the PHB110 rmtfs ARM64 companion package (1.1.1-2+salami1).
#
# Attribution:
#   The OnePlus OEM NV path mapping (/oem/nvbk/static, /oem/nvbk/dynamic, etc.)
#   comes directly from the open-source community upstream project
#   https://github.com/linux-msm/rmtfs at pinned commit
#   291e16dbd1f1c2cfc660ea7f77767571185e1a3a.
#   This script only rebuilds the upstream binary for Ubuntu 26.04 ARM64,
#   preserves Ubuntu's stock maintainer scripts/units, and adds the PHB110
#   storage drop-in (config/rmtfs-salami-storage.conf) so rmtfs runs in RAM
#   (-r -o /var/lib/rmtfs -s) once all six NV copies are present.
set -euo pipefail
umask 022

UPSTREAM_REPO="https://github.com/linux-msm/rmtfs.git"
UPSTREAM_COMMIT="291e16dbd1f1c2cfc660ea7f77767571185e1a3a"
BASE_VERSION="1.1.1-2"
SALAMI_VERSION="${BASE_VERSION}+salami1"

usage() {
    cat >&2 <<EOF
Usage:
  $0 STOCK_ARM64_DEB NEW_OUTPUT [RMTFS_SOURCE_DIR]

Arguments:
  STOCK_ARM64_DEB   Stock Ubuntu arm64 rmtfs .deb (e.g. rmtfs_${BASE_VERSION}_arm64.deb).
  NEW_OUTPUT        New output directory (must not already exist).
  RMTFS_SOURCE_DIR  Optional existing git checkout of linux-msm/rmtfs at
                    ${UPSTREAM_COMMIT}. If omitted, the script fetches that
                    exact upstream commit from ${UPSTREAM_REPO}.

Environment:
  CC                Compiler (defaults to aarch64-linux-gnu-gcc on non-arm64 hosts, gcc on arm64).
  STRIP             Strip tool (defaults to aarch64-linux-gnu-strip on non-arm64 hosts, strip on arm64).
  READELF           Readelf tool (defaults to aarch64-linux-gnu-readelf or readelf).
  PKG_CONFIG        pkg-config wrapper for arm64 (defaults to aarch64-linux-gnu-pkg-config on non-arm64).
  SYSROOT           Optional arm64 sysroot/include+lib prefix if cross-compiling without multiarch -dev.
EOF
    exit 2
}

if [[ $# -lt 2 || $# -gt 3 ]]; then
    usage
fi

repo=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
stock=$(realpath -e -- "$1")
out=$(realpath -m -- "$2")
src_arg=${3:-}
dropin="$repo/config/rmtfs-salami-storage.conf"

[[ -f "$dropin" ]] || { echo "Missing drop-in config: $dropin" >&2; exit 1; }
[[ ! -e "$out" ]] || { echo "Output directory already exists: $out" >&2; exit 1; }

host_arch=$(dpkg --print-architecture 2>/dev/null || uname -m)
if [[ "$host_arch" == "arm64" || "$host_arch" == "aarch64" ]]; then
    CC=${CC:-gcc}
    STRIP=${STRIP:-strip}
    READELF=${READELF:-readelf}
    PKG_CONFIG=${PKG_CONFIG:-pkg-config}
else
    CC=${CC:-aarch64-linux-gnu-gcc}
    STRIP=${STRIP:-aarch64-linux-gnu-strip}
    READELF=${READELF:-aarch64-linux-gnu-readelf}
    PKG_CONFIG=${PKG_CONFIG:-aarch64-linux-gnu-pkg-config}
fi

for tool in dpkg-deb make "$CC" "$STRIP" "$READELF"; do
    command -v "$tool" >/dev/null 2>&1 || { echo "Missing required tool: $tool" >&2; exit 1; }
done

mkdir -p -- "$out"
cd "$out"

if [[ -n "$src_arg" ]]; then
    src_dir=$(realpath -e -- "$src_arg")
    actual_commit=$(git -C "$src_dir" rev-parse HEAD)
    if [[ "$actual_commit" != "$UPSTREAM_COMMIT" ]]; then
        echo "Expected rmtfs commit $UPSTREAM_COMMIT, got $actual_commit" >&2
        exit 1
    fi
    cp -a "$src_dir" "$out/source"
else
    command -v git >/dev/null 2>&1 || { echo "git is required to fetch upstream rmtfs" >&2; exit 1; }
    git init -q "$out/source"
    git -C "$out/source" remote add origin "$UPSTREAM_REPO"
    git -C "$out/source" fetch --depth 1 origin "$UPSTREAM_COMMIT"
    git -C "$out/source" checkout -q FETCH_HEAD
fi

actual_commit=$(git -C "$out/source" rev-parse HEAD)
[[ "$actual_commit" == "$UPSTREAM_COMMIT" ]]
printf '%s\n' "$UPSTREAM_COMMIT" > "$out/SOURCE-COMMIT"

export DEB_HOST_ARCH=arm64
export DEB_BUILD_MAINT_OPTIONS=hardening=+all
build_cflags=$(dpkg-buildflags --get CFLAGS 2>/dev/null || printf '%s' '-O2 -fstack-protector-strong -fPIE')
build_cppflags=$(dpkg-buildflags --get CPPFLAGS 2>/dev/null || printf '%s' '-D_FORTIFY_SOURCE=3')
build_ldflags=$(dpkg-buildflags --get LDFLAGS 2>/dev/null || printf '%s' '-Wl,-z,relro -Wl,-z,now -pie')

extra_cflags=""
extra_ldflags=""
if [[ -n "${SYSROOT:-}" ]]; then
    extra_cflags="--sysroot=$SYSROOT"
    extra_ldflags="--sysroot=$SYSROOT"
fi

if command -v "$PKG_CONFIG" >/dev/null 2>&1; then
    qrtr_cflags=$($PKG_CONFIG --cflags libqrtr 2>/dev/null || true)
    qrtr_libs=$($PKG_CONFIG --libs libqrtr 2>/dev/null || printf '%s' '-lqrtr')
    udev_cflags=$($PKG_CONFIG --cflags libudev 2>/dev/null || true)
    udev_libs=$($PKG_CONFIG --libs libudev 2>/dev/null || printf '%s' '-ludev')
else
    qrtr_cflags=""
    qrtr_libs="-lqrtr"
    udev_cflags=""
    udev_libs="-ludev"
fi

make -C "$out/source" clean >/dev/null 2>&1 || true
make -C "$out/source" -j "${JOBS:-4}" \
    CC="$CC" \
    CFLAGS="$build_cflags $build_cppflags -ffile-prefix-map=$out=. $extra_cflags $qrtr_cflags $udev_cflags -Wall -g" \
    LDFLAGS="$build_ldflags $extra_ldflags $qrtr_libs $udev_libs" \
    rmtfs

# Verify binary architecture, runtime linkage, and upstream OnePlus OEM NV paths.
"$READELF" -h -l -d -V "$out/source/rmtfs" > "$out/ELF.txt"
grep -Fq 'Machine:                           AArch64' "$out/ELF.txt"
grep -Fq 'Shared library: [libqrtr.so.1]' "$out/ELF.txt"
grep -Fq 'Shared library: [libudev.so.1]' "$out/ELF.txt"
grep -aFq '/oem/nvbk/static' "$out/source/rmtfs"
grep -aFq '/oem/nvbk/dynamic' "$out/source/rmtfs"

# Repackage on top of the stock Ubuntu arm64 deb so maintainer scripts and units stay intact.
dpkg-deb -R "$stock" "$out/package"
install -m 0755 "$out/source/rmtfs" "$out/package/usr/bin/rmtfs"
"$STRIP" --strip-unneeded "$out/package/usr/bin/rmtfs"

install -Dm 0644 "$dropin" \
    "$out/package/usr/lib/systemd/system/rmtfs.service.d/50-salami-storage.conf"
if [[ -f "$out/source/LICENSE" ]]; then
    install -Dm 0644 "$out/source/LICENSE" \
        "$out/package/usr/share/doc/rmtfs/LICENSE.upstream"
fi
cat > "$out/package/usr/share/doc/rmtfs/salami-upstream.txt" <<EOF
linux-msm/rmtfs commit ${UPSTREAM_COMMIT}
Upstream open-source community project: https://github.com/linux-msm/rmtfs
EOF

sed -i "s/^Version: .*/Version: ${SALAMI_VERSION}/" "$out/package/DEBIAN/control"

(
    cd "$out/package"
    find usr -type f | LC_ALL=C sort | xargs md5sum > DEBIAN/md5sums
    md5sum --quiet --strict -c DEBIAN/md5sums
)

deb="$out/rmtfs_${SALAMI_VERSION}_arm64.deb"
dpkg-deb --root-owner-group --build "$out/package" "$deb"
[[ $(dpkg-deb -f "$deb" Version) == "$SALAMI_VERSION" ]]
[[ $(dpkg-deb -f "$deb" Architecture) == "arm64" ]]

(
    cd "$out"
    sha256sum "$(basename "$deb")" SOURCE-COMMIT ELF.txt > SHA256SUMS
    sha256sum "$stock" "$dropin" "$repo/scripts/build-salami-rmtfs.sh" > BUILD-INPUTS.sha256
)
cat "$out/SHA256SUMS"
