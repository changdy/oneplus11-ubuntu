#!/usr/bin/env bash
set -euo pipefail
umask 077

if [[ ${1:-} != --private-mounts ]]; then
    exec unshare --mount --propagation private bash "$0" --private-mounts "$@"
fi
shift
if [[ $# != 3 || $EUID != 0 ]]; then
    echo 'Usage (root): pack-field-kernel.sh PHOSH_BUILD UFS_LAYOUT NEW_OUTPUT' >&2
    exit 2
fi
repo=$(cd -- "$(dirname -- "$0")/../.." && pwd)
base=$(realpath -e -- "$1")
layout=$(realpath -e -- "$2")
out=$(realpath -m -- "$3")
[[ ! -e $out && ! -L $out ]]

work=$base/work
src=$work/kernel
obj=$work/kernel-build
packages=$work/kernel-package
release=$(<"$obj/include/config/kernel.release")
pkg=linux-image-$release.deb
(cd "$packages" && sha256sum --strict --quiet -c SHA256SUMS)
field=drivers/gpu/drm/msm/msm_mdss.c
ko=drivers/gpu/drm/msm/msm.ko

scratch=$(mktemp -d "$(dirname -- "$out")/field-display.XXXXXXXX")
cleanup() {
    for point in "$packages" "$src/$field" "$obj" "$scratch/original"; do
        if mountpoint -q "$point"; then umount "$point" || return; fi
    done
    rm -rf -- "$scratch"
}
trap cleanup EXIT
mkdir "$scratch/"{original,upper,work,packages}
install -D -m 0644 "$src/$field" "$scratch/source/$field"
patches=()
for patch in salami-mdss-probe-resume salami-mdss-icc-errors salami-mdss-runtime-hold; do
    path=$repo/patches/$patch.patch
    git -C "$scratch/source" apply --reverse --include="$field" "$path"
    patches+=("$path")
done
cmp "$scratch/source/$field" "/opt/salami-build/phosh-mdss-handoff-20261210T011937Z/work/kernel/$field"

mount --bind "$obj" "$scratch/original"
mount -o remount,bind,ro "$scratch/original"
mount -t overlay overlay -o "lowerdir=$scratch/original,upperdir=$scratch/upper,workdir=$scratch/work" "$obj"
mount --bind "$scratch/source/$field" "$src/$field"
make -C "$src" O="$obj" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- LOCALVERSION= -j"$(nproc)" modules
cmp "$obj/.config" "$scratch/original/.config"
cmp "$obj/Module.symvers" "$scratch/original/Module.symvers"

dpkg-deb -R "$packages/$pkg" "$scratch/deb"
relpath=lib/modules/$release/kernel/$ko
target=$scratch/deb/$relpath
vermagic=$(modinfo -F vermagic "$target")
depends=$(modinfo -F depends "$target")
aarch64-linux-gnu-strip --strip-debug -o "$target" "$obj/$ko"
[[ $(modinfo -F vermagic "$target") == "$vermagic" ]]
[[ $(modinfo -F depends "$target") == "$depends" ]]
if [[ -f $scratch/deb/DEBIAN/md5sums ]]; then
    sed -i "\\|  $relpath\$|d" "$scratch/deb/DEBIAN/md5sums"
    (cd "$scratch/deb" && md5sum "$relpath" >> DEBIAN/md5sums)
fi
dpkg-deb -Zgzip -z1 -b "$scratch/deb" "$scratch/packages/$pkg"
(cd "$scratch/packages" && sha256sum "$pkg" > SHA256SUMS)
mount --bind "$scratch/packages" "$packages"

SALAMI_TRIAL_RESET=8min bash "$repo/scripts/build-rpmh-ram-trial.sh" "$base" "$layout" "$out"
install -m 0600 "$scratch/packages/$pkg" "$out/$pkg"
install -m 0600 "$target" "$out/msm.ko"
sha256sum "$0" "${patches[@]}" > "$out/display-baseline-sources.sha256"
(
    cd "$out"
    sha256sum "$pkg" msm.ko display-baseline-sources.sha256 >> SHA256SUMS
    sha256sum --strict -c SHA256SUMS
)
