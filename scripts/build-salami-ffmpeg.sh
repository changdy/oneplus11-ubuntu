#!/usr/bin/env bash
# Build and package patched Ubuntu 26.04 ARM64 libavcodec62 for PHB110 qcom-iris V4L2 M2M.
set -euo pipefail
export LC_ALL=C
umask 077

if (( $# != 3 )); then
    echo "Usage: $0 FFMPEG_SOURCE_DIR RESOLUTE_ARM64_CHROOT NEW_OUTPUT_DIR" >&2
    exit 2
fi

src_in=$(realpath -e -- "$1")
chroot=$(realpath -e -- "$2")
out=$(realpath -m -- "$3")
repo=$(cd -- "$(dirname -- "$0")/.." && pwd)
patch_file=$repo/patches/ffmpeg-salami-iris-v4l2m2m.patch
version="7:8.0.1-3ubuntu2+salami1"
deb_ver="8.0.1-3ubuntu2+salami1"

if [[ -e $out || -L $out ]]; then
    echo "Output directory must not exist: $out" >&2
    exit 2
fi
mkdir -p "$out/artifacts"

work=${SALAMI_FFMPEG_WORK:-"$chroot/tmp/salami-ffmpeg-build.$$"}
cleanup() {
    if [[ -z ${SALAMI_FFMPEG_KEEP_WORK:-} ]]; then
        rm -rf -- "$work"
    fi
}
trap cleanup EXIT

if [[ ! -f "$work/ffmpeg/debian/standard/ffbuild/config.mak" ]]; then
    rm -rf -- "$work"
    mkdir -p "$work"
    cp -a -- "$src_in" "$work/ffmpeg"
    (
        cd "$work/ffmpeg"
        patch -p1 --batch --fuzz=0 < "$patch_file"
    )
fi

# Download the matching unmodified Ubuntu FFmpeg library closure as a base and rollback set.
mkdir -p "$out/artifacts/orig"
chroot "$chroot" /bin/bash -euo pipefail -c '
    cd /tmp
    rm -f libavcodec62_*_arm64.deb libavformat62_*_arm64.deb \
          libavfilter11_*_arm64.deb libavdevice62_*_arm64.deb
    apt-get download \
        libavcodec62=7:8.0.1-3ubuntu2 \
        libavformat62=7:8.0.1-3ubuntu2 \
        libavfilter11=7:8.0.1-3ubuntu2 \
        libavdevice62=7:8.0.1-3ubuntu2
'
for pkg_name in libavcodec62 libavformat62 libavfilter11 libavdevice62; do
    deb_path=$(find "$chroot/tmp" -maxdepth 1 -name "${pkg_name}_*_arm64.deb" -print -quit)
    if [[ -z $deb_path ]]; then
        echo "Failed to download original ${pkg_name}=7:8.0.1-3ubuntu2" >&2
        exit 1
    fi
    cp -p -- "$deb_path" "$out/artifacts/orig/"
    rm -f -- "$deb_path"
done

# Build only the standard flavor shared libraries with Ubuntu 26.04 flags.
build_rel="/tmp/$(basename "$work")/ffmpeg"
jobs=$(nproc)
chroot "$chroot" /bin/bash -euo pipefail -c "
    export LC_ALL=C
    export DEB_LDFLAGS_MAINT_STRIP=-Wl,-Bsymbolic-functions
    cd '$build_rel'
    mkdir -p debian/standard
    cd debian/standard
    if [[ ! -f ffbuild/config.mak ]]; then
        ../../configure \
        --prefix=/usr \
        --extra-version=3ubuntu2+salami1 \
        --toolchain=hardened \
        --libdir=/usr/lib/aarch64-linux-gnu \
        --incdir=/usr/include/aarch64-linux-gnu \
        --arch=arm64 \
        --enable-gpl \
        --disable-stripping \
        --disable-pocketsphinx \
        --disable-libcaca \
        --disable-libmfx \
        --disable-omx \
        --enable-gnutls \
        --enable-libaom \
        --enable-libass \
        --enable-libbs2b \
        --enable-libcdio \
        --enable-libcodec2 \
        --enable-libdav1d \
        --enable-libflite \
        --enable-libfontconfig \
        --enable-libfreetype \
        --enable-libfribidi \
        --enable-libglslang \
        --enable-libgme \
        --enable-libgsm \
        --enable-libharfbuzz \
        --enable-libmp3lame \
        --enable-libmysofa \
        --enable-libopenjpeg \
        --enable-libopenmpt \
        --enable-libopus \
        --enable-librubberband \
        --enable-libshine \
        --enable-libsnappy \
        --enable-libsoxr \
        --enable-libspeex \
        --enable-libtheora \
        --enable-libtwolame \
        --enable-libvidstab \
        --enable-libvorbis \
        --enable-libvpx \
        --enable-libwebp \
        --enable-libx265 \
        --enable-libxml2 \
        --enable-libxvid \
        --enable-libzimg \
        --enable-openal \
        --enable-opencl \
        --enable-opengl \
        --disable-sndio \
        --disable-libvpl \
        --enable-shared \
        --enable-libdc1394 \
        --enable-libdrm \
        --enable-libiec61883 \
        --enable-chromaprint \
        --enable-frei0r \
        --enable-ladspa \
        --enable-libbluray \
        --enable-libdvdnav \
        --enable-libdvdread \
        --enable-libjack \
        --enable-libjxl \
        --enable-libpulse \
        --enable-librabbitmq \
        --enable-librist \
        --enable-libsrt \
        --enable-libssh \
        --enable-libsvtav1 \
        --enable-libx264 \
        --enable-libzmq \
        --enable-libzvbi \
        --enable-lv2 \
        --enable-sdl2 \
        --enable-libplacebo \
        --enable-librav1e \
        --enable-librsvg
    fi
    make -j'$jobs' libavcodec/libavcodec.so
"

built_so="$work/ffmpeg/debian/standard/libavcodec/libavcodec.so.62"
test -s "$built_so"
cp -p -- "$built_so" "$out/libavcodec.so.62.11.100"
aarch64-linux-gnu-strip --strip-unneeded "$out/libavcodec.so.62.11.100"
built_so="$out/libavcodec.so.62.11.100"

# Verify ABI compatibility against the unmodified Ubuntu libavcodec62 deb.
orig_extract="$out/orig-extract"
orig_codec_deb=$(find "$out/artifacts/orig" -maxdepth 1 -name 'libavcodec62_*_arm64.deb' -print -quit)
dpkg-deb --raw-extract "$orig_codec_deb" "$orig_extract"
orig_so="$orig_extract/usr/lib/aarch64-linux-gnu/libavcodec.so.62.11.100"
readelf -h "$built_so" | grep -q 'AArch64'
diff -u <(readelf -d "$orig_so" | awk '/SONAME|NEEDED/{print $NF}' | sort) \
        <(readelf -d "$built_so" | awk '/SONAME|NEEDED/{print $NF}' | sort)
diff -u <(nm -D --defined-only "$orig_so" | awk '$3 ~ /@LIBAVCODEC_/{print $3}' | sort) \
        <(nm -D --defined-only "$built_so" | awk '$3 ~ /@LIBAVCODEC_/{print $3}' | sort)
rm -rf -- "$orig_extract"

# Repack libavcodec62 (with patched .so) and its exact-version-locked siblings
# (libavformat62, libavfilter11, libavdevice62) keeping unmodified binaries.
for pkg_name in libavcodec62 libavformat62 libavfilter11 libavdevice62; do
    pkg="$out/pkg-${pkg_name}"
    orig_artifact=$(find "$out/artifacts/orig" -maxdepth 1 -name "${pkg_name}_*_arm64.deb" -print -quit)
    dpkg-deb --raw-extract "$orig_artifact" "$pkg"
    if [[ $pkg_name == libavcodec62 ]]; then
        install -m 0644 "$built_so" "$pkg/usr/lib/aarch64-linux-gnu/libavcodec.so.62.11.100"
    fi
    size=$(du -sk --exclude=DEBIAN "$pkg" | cut -f1)
    sed -i \
        -e "s/^Version:.*/Version: ${version}/" \
        -e "s/^Installed-Size:.*/Installed-Size: ${size}/" \
        -e "s/libavcodec62 (= 7:8.0.1-3ubuntu2)/libavcodec62 (= ${version})/g" \
        -e "s/libavformat62 (= 7:8.0.1-3ubuntu2)/libavformat62 (= ${version})/g" \
        -e "s/libavfilter11 (= 7:8.0.1-3ubuntu2)/libavfilter11 (= ${version})/g" \
        -e "s/libavdevice62 (= 7:8.0.1-3ubuntu2)/libavdevice62 (= ${version})/g" \
        "$pkg/DEBIAN/control"
    (
        cd "$pkg"
        find . -path './DEBIAN' -prune -o -type f -printf '%P\0' | sort -z | xargs -0 md5sum > DEBIAN/md5sums
    )
    dpkg-deb --root-owner-group --build "$pkg" "$out/artifacts/${pkg_name}_${deb_ver}_arm64.deb"
    rm -rf -- "$pkg"
done

{
    printf 'version=%s\n' "$version"
    printf 'orig-codec-deb=%s\n' "$(basename "$orig_codec_deb")"
    printf 'orig-codec-deb-sha256=%s\n' "$(sha256sum "$orig_codec_deb" | cut -d' ' -f1)"
    printf 'patch-sha256=%s\n' "$(sha256sum "$patch_file" | cut -d' ' -f1)"
    printf 'built-so-sha256=%s\n' "$(sha256sum "$built_so" | cut -d' ' -f1)"
    printf 'git-commit=%s\n' "$(git -C "$repo" rev-parse HEAD 2>/dev/null || echo unknown)"
} > "$out/artifacts/SOURCES.txt"
(cd "$out/artifacts" && sha256sum -- *.deb orig/*.deb SOURCES.txt > SHA256SUMS)
printf 'Built 4-package FFmpeg Iris set in %s/artifacts\n' "$out"
