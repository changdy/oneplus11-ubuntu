#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 2 || ( $1 != probe && $1 != phosh ) ]]; then
    echo 'Usage: bash scripts/build.sh {probe|phosh} NEW_OUTPUT_DIRECTORY' >&2
    exit 2
fi
profile=$1
project=$(cd -- "$(dirname -- "$0")/.." && pwd)
reference=${SALAMI_REFERENCE:-$project/references/oneplus11-mainline-linux}
reference=$(realpath -e -- "$reference")
reference_commit=f0dde104e823232dd484c0087749482767492068
kernel_commit=f2941a66b02ad4e71ca2b219368bac57c8bf8c50
mkbootimg_commit=954bc3ead5e679005fddf3484d247f2557b3c2c9
avb_commit=c92ce4cb9a1b6d20a1bc11b7e5864af9f78615bb
audio_commit=d6bb205aca5f4b8fa6b2f44cf8b5f6a081cbf037

if [[ $(uname -s) != Linux ]]; then
    echo 'Use a Linux build host.' >&2
    exit 2
fi
case $(uname -m) in
    aarch64) busybox=$(command -v busybox) ;;
    x86_64) busybox=${SALAMI_ARM64_BUSYBOX:?set the path to a static ARM64 BusyBox (see README.md)} ;;
    *) echo 'Use ARM64 or x86-64 Linux.' >&2; exit 2 ;;
esac
busybox=$(realpath -e -- "$busybox")
output=$(realpath -m -- "$2")
# Kbuild's initramfs file list uses whitespace to separate fields.
if [[ $output == *[!a-zA-Z0-9_./+-]* ]]; then
    echo 'Use an output path made up of letters, digits, dots, underscores, slashes, + or -.' >&2
    exit 2
fi
tools=(aarch64-linux-gnu-gcc gcc git make patch python3 readelf tar dpkg-deb bc bison flex openssl)
if [[ $profile == phosh ]]; then
    if [[ $EUID != 0 || ! -r ${SALAMI_PASSWORD_HASH_FILE:-} ]]; then
        echo 'Phosh builds require root and SALAMI_PASSWORD_HASH_FILE (see README.md).' >&2
        exit 2
    fi
    export SALAMI_PASSWORD_HASH_FILE
    tools+=(alsatplg m4 mmdebstrap xz zstd)
fi
for tool in "${tools[@]}"; do
    command -v "$tool" >/dev/null || { echo "Missing build tool: $tool" >&2; exit 2; }
done
if [[ $(LC_ALL=C readelf -h "$busybox" | awk '/Machine:/ {print $2}') != AArch64 ]] ||
    [[ $(LC_ALL=C readelf -l "$busybox") == *INTERP* ]]; then
    echo 'BusyBox must be a statically linked ARM64 executable.' >&2
    exit 2
fi
if [[ $profile == phosh && $(uname -m) == x86_64 ]]; then
    if ! grep -qx enabled /proc/sys/fs/binfmt_misc/qemu-aarch64 ||
        ! grep -q '^flags:.*F' /proc/sys/fs/binfmt_misc/qemu-aarch64; then
        echo 'Enable qemu-aarch64 binfmt_misc with the F flag for ARM64 chroots.' >&2
        exit 2
    fi
fi
git -c safe.directory="$reference" -C "$reference" cat-file -e "$reference_commit^{commit}"

# Reserve a fresh directory and publish only after verification succeeds.
if [[ $profile == phosh ]]; then
    mkdir -m 700 -- "$output"
    umask 022
else
    mkdir -- "$output"
fi
work=$output/work
stage=$work/reference
mkdir -p "$stage" "$work/delivery"
git -c safe.directory="$reference" -C "$reference" archive "$reference_commit" | tar -xf - -C "$stage"

fetch_commit() {
    local directory=$1 url=$2 commit=$3
    local cache=${SALAMI_SOURCE_CACHE:-}
    if [[ -n $cache ]]; then
        cache=$cache/${directory##*/}.git
        if [[ -d $cache ]]; then
            url=$(realpath -e -- "$cache")
        fi
    fi
    git init -q "$directory"
    git -c safe.directory="$url" -C "$directory" fetch --depth=1 "$url" "$commit"
    git -C "$directory" checkout -q --detach FETCH_HEAD
    [[ $(git -C "$directory" rev-parse HEAD) == "$commit" ]]
}

fetch_commit "$work/kernel" https://github.com/denialwm/linux-perpetua.git "$kernel_commit"
fetch_commit "$work/mkbootimg" https://android.googlesource.com/platform/system/tools/mkbootimg "$mkbootimg_commit"
fetch_commit "$work/avb" https://android.googlesource.com/platform/external/avb "$avb_commit"

patch --batch --forward -d "$stage" -p1 < "$project/patches/usb-root.patch"
patch --batch --forward -d "$stage" -p1 < "$project/patches/probe-image-only.patch"
if [[ $profile == phosh ]]; then
    # UAS storage needs its driver before switch_root, just like USB mass storage.
    sed -i '/^CONFIG_USB_UAS=/d; /^CONFIG_EXT4_FS=/d' "$stage/kernel/kernel.config"
    printf '\nCONFIG_USB_UAS=y\nCONFIG_EXT4_FS=y\n' >> "$stage/kernel/kernel.config"
fi
sh "$stage/tools/apply-kernel-patches.sh" "$work/kernel"
mkdir "$work/initramfs"
install -m 755 "$busybox" "$work/initramfs/busybox"
gcc -O2 "$work/kernel/usr/gen_init_cpio.c" -o "$work/initramfs/gen_init_cpio"
ramfs_args=()
if [[ $profile == phosh ]]; then
    mkdir -p "$work/initramfs/extra/etc"
    printf '%s\n' salami_phosh_usb > "$work/initramfs/extra/etc/root-partlabel"
    ramfs_args+=("$work/initramfs/extra")
fi
build_id="${profile}-${reference_commit:0:8}-$(date -u +%Y%m%dT%H%M%SZ)"
sh "$stage/tools/build-ramfs.sh" "$work/initramfs/busybox" "$work/initramfs/gen_init_cpio" \
    "$work/initramfs" "$build_id" "${ramfs_args[@]}"
export MKBOOTIMG=$work/mkbootimg/mkbootimg.py AVBTOOL=$work/avb/avbtool.py
export CROSS_COMPILE=aarch64-linux-gnu-
boot_only=0
if [[ $profile == probe ]]; then
    boot_only=1
fi
SALAMI_BOOT_ONLY=$boot_only sh "$stage/tools/build-kernel.sh" "$work/kernel" "$work/kernel-build" "$work/kernel-package" \
    "$work/initramfs/firstboot.cpio" "-salami-$profile"

release="7.3.5-salami-$profile"
kernel_deb=$work/kernel-package/linux-image-$release.deb
test -s "$work/kernel-package/boot.img"
if [[ $profile == probe ]]; then
    [[ $(<"$work/kernel-package/kernel-release.txt") == "$release" ]]
    if grep -q '/etc/root-partlabel' "$work/initramfs/rootfs.list"; then
        echo 'The RAM probe cannot have a root partition selector.' >&2
        exit 1
    fi
    cp "$work/kernel-package/boot.img" "$work/delivery/boot-ramprobe.img"
else
    test -s "$kernel_deb"
    for config in CONFIG_USB_STORAGE=y CONFIG_USB_UAS=y CONFIG_EXT4_FS=y; do
        grep -Fxq "$config" "$work/kernel-package/kernel.config"
    done
    fetch_commit "$work/audioreach-topology" https://github.com/linux-msm/audioreach-topology.git "$audio_commit"
    bash "$project/scripts/build-rootfs.sh" "$work" "$kernel_deb" "$release"
    cp "$work/kernel-package/boot.img" "$work/delivery/boot-phosh-usb.img"
    cp "$kernel_deb" "$work/delivery/"
fi
cp "$work/initramfs/build-id.txt" "$work/delivery/"
cp "$work/kernel-package/kernel.config" "$work/delivery/"
printf 'profile=%s\nreference=%s\nkernel-base=%s\nmkbootimg=%s\navb=%s\n' \
    "$profile" "$reference_commit" "$kernel_commit" "$mkbootimg_commit" "$avb_commit" \
    > "$work/delivery/SOURCES.txt"
printf 'busybox-sha256=%s\n' "$(sha256sum -- "$busybox" | cut -d ' ' -f 1)" >> "$work/delivery/SOURCES.txt"
if [[ $profile == phosh ]]; then
    printf 'audioreach-topology=%s\n' "$audio_commit" >> "$work/delivery/SOURCES.txt"
fi
(cd "$work/delivery" && sha256sum -- *) > "$work/SHA256SUMS"
mv "$work/SHA256SUMS" "$work/delivery/"
mv "$work/delivery" "$output/artifacts"
printf 'Build complete: %s/artifacts\n' "$output"
