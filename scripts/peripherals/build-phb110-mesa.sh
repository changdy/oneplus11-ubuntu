#!/usr/bin/env bash
# Build and package patched Ubuntu 26.04 ARM64 Mesa 26.2.4-1ubuntu1~26.04.1+salami1
# fixing gallivm/llvmpipe/lavapipe SIGILL (SVE ptrue on Cortex-X3 without SVE) on PHB110 (SM8550).
set -euo pipefail
export LC_ALL=C
umask 022

REPO=$(cd "$(dirname "$0")/../.." && pwd)
BASE_CHROOT=${BASE_CHROOT:-/opt/salami-build/ffmpeg-iris-20261224/chroot}
WORK=${WORK:-/opt/salami-build/mesa-salami-20261225}
OUT=${OUT:-$REPO/build/mesa-salami-20261225}
PATCH_FILE="$REPO/patches/mesa-salami-aarch64-cpu-features.patch"
UPSTREAM_VER="26.2.4-1ubuntu1~26.04.1"
SALAMI_VER="${UPSTREAM_VER}+salami1"
JOBS=${JOBS:-$(nproc)}
PKGS=(mesa-libgallium mesa-vulkan-drivers libgbm1 libgbm-dev libegl-mesa0 libgl1-mesa-dri libglx-mesa0)

[[ $EUID == 0 ]] || { echo "Run as root in WSL SalamiBuild-Ubuntu" >&2; exit 2; }
[[ -d $BASE_CHROOT ]] || { echo "Missing base chroot: $BASE_CHROOT" >&2; exit 2; }
[[ -f $PATCH_FILE ]] || { echo "Missing patch: $PATCH_FILE" >&2; exit 2; }
if [[ -e $OUT/artifacts/SHA256SUMS ]]; then
    echo "Output directory already contains SHA256SUMS: $OUT" >&2
    exit 2
fi

mkdir -p "$WORK"/{upper,work,chroot,cache} "$OUT/artifacts/orig" "$OUT/logs"

if [[ ! -d "$WORK/src/mesa-26.2.4" ]]; then
    rm -rf "$WORK/src"
    mkdir -p "$WORK/src"
    echo "=== Fetching Ubuntu mesa source ${UPSTREAM_VER} ==="
    unshare --mount --propagation private bash -euo pipefail -s -- "$BASE_CHROOT" "$WORK" "$UPSTREAM_VER" <<'SRCEOF'
base=$1 work=$2 ver=$3
mount -t overlay overlay -o "lowerdir=$base,upperdir=$work/upper,workdir=$work/work" "$work/chroot"
mount --bind /dev "$work/chroot/dev"
mount -t proc proc "$work/chroot/proc"
mount -t sysfs sysfs "$work/chroot/sys"
rm -f "$work/chroot/etc/resolv.conf"
cp /etc/resolv.conf "$work/chroot/etc/resolv.conf"
chroot "$work/chroot" bash -euo pipefail -c "
    apt-get update
    rm -rf /tmp/mesa-src && mkdir -p /tmp/mesa-src
    cd /tmp/mesa-src
    apt-get source mesa='${ver}'
"
mv "$work/chroot/tmp/mesa-src"/mesa-26.2.4 "$work/src/mesa-26.2.4"
cp -a "$work/chroot/tmp/mesa-src"/mesa_* "$work/cache/" 2>/dev/null || true
rm -rf "$work/chroot/tmp/mesa-src"
SRCEOF
fi

echo "=== Running Mesa overlay chroot build ==="
unshare --mount --propagation private bash -euo pipefail -s -- \
    "$REPO" "$BASE_CHROOT" "$WORK" "$OUT" "$PATCH_FILE" "$UPSTREAM_VER" "$SALAMI_VER" "$JOBS" "${PKGS[@]}" <<'EOF'
repo=$1 base=$2 work=$3 out=$4 patch_file=$5 upstream_ver=$6 salami_ver=$7 jobs=$8
shift 8
pkgs=("$@")

mount -t overlay overlay -o "lowerdir=$base,upperdir=$work/upper,workdir=$work/work" "$work/chroot"
mount --bind /dev "$work/chroot/dev"
mount -t proc proc "$work/chroot/proc"
mount -t sysfs sysfs "$work/chroot/sys"
rm -f "$work/chroot/etc/resolv.conf"
cp /etc/resolv.conf "$work/chroot/etc/resolv.conf"

# 1. Download unmodified stock Ubuntu .debs for repacking and rollback
dl_args=()
for p in "${pkgs[@]}"; do dl_args+=("${p}=${upstream_ver}"); done
chroot "$work/chroot" bash -euo pipefail -c "
    export LC_ALL=C DEBIAN_FRONTEND=noninteractive
    mkdir -p /tmp/orig-debs
    rm -f /tmp/orig-debs/*.deb
    cd /tmp/orig-debs
    apt-get update
    apt-get download ${dl_args[*]}
" 2>&1 | tee "$out/logs/download-orig.log"

cp -a "$work/chroot/tmp/orig-debs/"*.deb "$out/artifacts/orig/"
rm -rf "$work/chroot/tmp/orig-debs"

# 2. Install only the build deps needed for gallium (freedreno,llvmpipe,softpipe,zink,virgl) + vulkan (swrast)
chroot "$work/chroot" bash -euo pipefail -c '
    export LC_ALL=C DEBIAN_FRONTEND=noninteractive
    apt-get install -y --no-install-recommends \
        meson ninja-build pkg-config \
        python3-mako python3-yaml python3-packaging \
        bison flex glslang-tools \
        llvm-22-dev \
        libdrm-dev libexpat1-dev zlib1g-dev libzstd-dev libelf-dev libsensors-dev \
        libwayland-dev wayland-protocols libwayland-egl-backend-dev \
        libx11-dev libx11-xcb-dev libxcb-dri3-dev libxcb-present-dev \
        libxcb-randr0-dev libxcb-shm0-dev libxcb-sync-dev libxcb-xfixes0-dev \
        libxcb-glx0-dev libxshmfence-dev libxxf86vm-dev libxext-dev libxrandr-dev \
        libdisplay-info-dev libglvnd-dev libvulkan-dev \
        libpng-dev spirv-tools libclc-22-dev \
        libudev-dev
' 2>&1 | tee "$out/logs/apt-builddeps.log"

# 3. Copy source into chroot and apply exact upstream patch (reuse if already configured)
src="$work/chroot/build-work/mesa-26.2.4"
if [[ ! -f "$src/build-salami/build.ninja" ]]; then
    rm -rf "$work/chroot/build-work"
    mkdir -p "$work/chroot/build-work"
    cp -a "$work/src/mesa-26.2.4" "$src"
    patch -d "$src" -p1 --batch --fuzz=0 < "$patch_file" 2>&1 | tee "$out/logs/patch.log"
    # Critical: keep SONAME identical to stock Ubuntu mesa-libgallium
    printf '%s\n' "$upstream_ver" > "$src/VERSION"
fi

# 4. Configure and build ONLY libgallium and libvulkan_lvp.so
chroot "$work/chroot" bash -euo pipefail -c "
    export LC_ALL=C
    export PATH=/usr/lib/llvm-22/bin:\$PATH
    cd /build-work/mesa-26.2.4
    if [[ ! -f build-salami/build.ninja ]]; then
        eval \"\$(dpkg-buildflags --export=sh)\"
        meson setup build-salami \
            --prefix=/usr \
            --libdir=lib/aarch64-linux-gnu \
            --buildtype=plain \
            -Db_ndebug=true \
            -Dplatforms=x11,wayland \
            -Dgallium-drivers=freedreno,llvmpipe,softpipe,zink,virgl \
            -Dvulkan-drivers=swrast \
            -Dvulkan-layers= \
            -Dglx-direct=true \
            -Dgbm=enabled \
            -Dgles1=disabled \
            -Dgles2=enabled \
            -Dglvnd=enabled \
            -Dllvm=enabled \
            -Dgallium-extra-hud=true \
            -Dlmsensors=enabled \
            -Dgallium-va=disabled \
            -Dgallium-rusticl=false \
            -Dteflon=false \
            -Dvalgrind=disabled \
            -Dbuild-tests=false \
            -Dtools=
    fi

    t_gallium='src/gallium/targets/dri/libgallium-${upstream_ver}.so'
    t_lvp='src/gallium/targets/lavapipe/libvulkan_lvp.so'
    echo \"TARGETS: gallium=\$t_gallium lvp=\$t_lvp\"
    ninja -C build-salami -j'$jobs' \"\$t_gallium\" \"\$t_lvp\"
" 2>&1 | tee "$out/logs/build.log"

built_gallium=$(find "$src/build-salami" -name "libgallium-${upstream_ver}.so" -type f -print -quit)
built_lvp=$(find "$src/build-salami" -name "libvulkan_lvp.so" -type f -print -quit)
test -s "$built_gallium" && test -s "$built_lvp"

cp -p "$built_gallium" "$out/libgallium-${upstream_ver}.so"
cp -p "$built_lvp" "$out/libvulkan_lvp.so"
aarch64-linux-gnu-strip --strip-unneeded "$out/libgallium-${upstream_ver}.so" "$out/libvulkan_lvp.so"

# 5. ABI & symbol checks
echo "=== Verifying ELF arch, getHostCPUFeatures import, SONAME, and symbol compatibility ==="
for so in "$out/libgallium-${upstream_ver}.so" "$out/libvulkan_lvp.so"; do
    readelf -h "$so" | grep -F 'AArch64' >/dev/null
    nm -D "$so" | grep -F 'getHostCPUFeatures' >/dev/null
    echo "OK getHostCPUFeatures imported by $(basename "$so")"
done

orig_work="$out/orig-check"
rm -rf "$orig_work"
mkdir -p "$orig_work"/{gallium,vulkan,egl,gbm,glx,dri}
dpkg-deb --raw-extract "$out/artifacts/orig/mesa-libgallium_${upstream_ver}_arm64.deb" "$orig_work/gallium"
dpkg-deb --raw-extract "$out/artifacts/orig/mesa-vulkan-drivers_${upstream_ver}_arm64.deb" "$orig_work/vulkan"
dpkg-deb --raw-extract "$out/artifacts/orig/libegl-mesa0_${upstream_ver}_arm64.deb" "$orig_work/egl"
dpkg-deb --raw-extract "$out/artifacts/orig/libgbm1_${upstream_ver}_arm64.deb" "$orig_work/gbm"
dpkg-deb --raw-extract "$out/artifacts/orig/libglx-mesa0_${upstream_ver}_arm64.deb" "$orig_work/glx"
dpkg-deb --raw-extract "$out/artifacts/orig/libgl1-mesa-dri_${upstream_ver}_arm64.deb" "$orig_work/dri"

orig_gallium="$orig_work/gallium/usr/lib/aarch64-linux-gnu/libgallium-${upstream_ver}.so"
orig_lvp="$orig_work/vulkan/usr/lib/aarch64-linux-gnu/libvulkan_lvp.so"

diff -u <(readelf -d "$orig_gallium" | awk '/SONAME/{print $NF}') \
        <(readelf -d "$out/libgallium-${upstream_ver}.so" | awk '/SONAME/{print $NF}')
diff -u <(readelf -d "$orig_lvp" | awk '/SONAME/{print $NF}') \
        <(readelf -d "$out/libvulkan_lvp.so" | awk '/SONAME/{print $NF}')

echo "--- NEEDED diff (libgallium) ---"
diff -u <(readelf -d "$orig_gallium" | awk '/NEEDED/{print $NF}' | sort) \
        <(readelf -d "$out/libgallium-${upstream_ver}.so" | awk '/NEEDED/{print $NF}' | sort) || true
echo "--- NEEDED diff (libvulkan_lvp) ---"
diff -u <(readelf -d "$orig_lvp" | awk '/NEEDED/{print $NF}' | sort) \
        <(readelf -d "$out/libvulkan_lvp.so" | awk '/NEEDED/{print $NF}' | sort) || true

# Verify 100% of undefined @libgallium symbols required by stock consumers are defined
python3 - "$out/libgallium-${upstream_ver}.so" "$upstream_ver" \
    "$orig_work/egl" "$orig_work/gbm" "$orig_work/glx" "$orig_work/dri" <<'PY'
import subprocess, sys, pathlib
gallium_so, ver, *dirs = sys.argv[1:]
tag = f"@libgallium-{ver}.so"
def nm_syms(path, flag):
    out = subprocess.check_output(["nm", "-D", flag, path], text=True)
    syms = set()
    for line in out.splitlines():
        parts = line.split()
        if parts:
            syms.add(parts[-1])
    return syms

defined = {s.replace("@@", "@") for s in nm_syms(gallium_so, "--defined-only") if tag in s}
print(f"Defined {tag} symbols in new libgallium: {len(defined)}")
missing_total = 0
for d in dirs:
    for p in pathlib.Path(d).rglob("*.so*"):
        if p.is_symlink() or not p.is_file():
            continue
        undef = {s for s in nm_syms(str(p), "--undefined-only") if tag in s}
        if not undef:
            continue
        missing = sorted(undef - defined)
        print(f"  {p.name}: requires {len(undef)}, missing {len(missing)}")
        if missing:
            print("   MISSING:", missing)
            missing_total += len(missing)
if missing_total:
    sys.exit(1)
print("ALL CONSUMER SYMBOLS SATISFIED!")
PY

# Inspect stock *_drv_video.so hardlinks in mesa-libgallium
echo "--- Stock mesa-libgallium dri/*.so ---"
ls -li "$orig_work/gallium/usr/lib/aarch64-linux-gnu/libgallium-${upstream_ver}.so" "$orig_work/gallium/usr/lib/aarch64-linux-gnu/dri/" || true

rm -rf "$orig_work"

# 6. Repack 7-package closure on native Linux tmpdir (avoid drvfs 0777 DEBIAN perms)
echo "=== Repacking 7-package closure ${salami_ver} ==="
repack_root=$(mktemp -d /tmp/mesa-repack.XXXXXX)
trap 'rm -rf "$repack_root"' EXIT
for p in "${pkgs[@]}"; do
    pkgdir="$repack_root/pkg-${p}"
    orig_deb="$out/artifacts/orig/${p}_${upstream_ver}_arm64.deb"
    rm -rf "$pkgdir"
    dpkg-deb --raw-extract "$orig_deb" "$pkgdir"
    if [[ $p == mesa-libgallium ]]; then
        install -m 0644 "$out/libgallium-${upstream_ver}.so" "$pkgdir/usr/lib/aarch64-linux-gnu/libgallium-${upstream_ver}.so"
        rm -f "$pkgdir/usr/lib/aarch64-linux-gnu/dri/"*_drv_video.so
    elif [[ $p == mesa-vulkan-drivers ]]; then
        install -m 0644 "$out/libvulkan_lvp.so" "$pkgdir/usr/lib/aarch64-linux-gnu/libvulkan_lvp.so"
    fi
    size=$(du -sk --exclude=DEBIAN "$pkgdir" | cut -f1)
    sed -i \
        -e "s/^Version:.*/Version: ${salami_ver}/" \
        -e "s/^Installed-Size:.*/Installed-Size: ${size}/" \
        -e "s/mesa-libgallium (= ${upstream_ver})/mesa-libgallium (= ${salami_ver})/g" \
        -e "s/mesa-vulkan-drivers (= ${upstream_ver})/mesa-vulkan-drivers (= ${salami_ver})/g" \
        -e "s/libgbm1 (= ${upstream_ver})/libgbm1 (= ${salami_ver})/g" \
        -e "s/libgbm-dev (= ${upstream_ver})/libgbm-dev (= ${salami_ver})/g" \
        -e "s/libegl-mesa0 (= ${upstream_ver})/libegl-mesa0 (= ${salami_ver})/g" \
        -e "s/libgl1-mesa-dri (= ${upstream_ver})/libgl1-mesa-dri (= ${salami_ver})/g" \
        -e "s/libglx-mesa0 (= ${upstream_ver})/libglx-mesa0 (= ${salami_ver})/g" \
        "$pkgdir/DEBIAN/control"
    chmod 0755 "$pkgdir/DEBIAN"
    (
        cd "$pkgdir"
        find . -path './DEBIAN' -prune -o -type f -printf '%P\0' | sort -z | xargs -0 md5sum > DEBIAN/md5sums
    )
    dpkg-deb --root-owner-group --build "$pkgdir" "$out/artifacts/${p}_${salami_ver}_arm64.deb"
    rm -rf "$pkgdir"
done

{
    printf 'upstream-version=%s\n' "$upstream_ver"
    printf 'salami-version=%s\n' "$salami_ver"
    printf 'upstream-commit=0e230a5ffcf2b05598ace6662374b351533cf523\n'
    printf 'upstream-main-commit=65b4a553b3f54f62f0732c7c249a8da56d3b27fa\n'
    printf 'patch-sha256=%s\n' "$(sha256sum "$patch_file" | cut -d' ' -f1)"
    printf 'libgallium-sha256=%s\n' "$(sha256sum "$out/libgallium-${upstream_ver}.so" | cut -d' ' -f1)"
    printf 'libvulkan-lvp-sha256=%s\n' "$(sha256sum "$out/libvulkan_lvp.so" | cut -d' ' -f1)"
    printf 'git-commit=%s\n' "$(git -C "$repo" rev-parse HEAD 2>/dev/null || echo unknown)"
    printf 'note=mesa-libgallium built with -Dgallium-drivers=freedreno,llvmpipe,softpipe,zink,virgl -Dgallium-va=disabled (unused *_drv_video.so omitted); mesa-vulkan-drivers replaces only libvulkan_lvp.so\n'
} > "$out/artifacts/SOURCES.txt"

(cd "$out/artifacts" && sha256sum -- *.deb orig/*.deb SOURCES.txt > SHA256SUMS)
echo "=== DONE: $out/artifacts ==="
ls -lh "$out/artifacts/"*.deb
EOF
