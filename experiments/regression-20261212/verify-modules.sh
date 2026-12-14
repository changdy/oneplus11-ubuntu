#!/bin/bash
# Validate the two modules against the actual post-December-10 deployment.
set -euo pipefail
if [[ ${1:-} != --private ]]; then
    exec unshare --mount --propagation private bash "$0" --private "$@"
fi
shift
[[ $EUID == 0 && $# -ge 1 ]]
here=$(cd "$(dirname "$0")" && pwd)
repo=$(realpath "$here/../..")
out="$here/$1"
[[ $1 =~ ^[a-z0-9-]+$ && ! -e $out ]]
shift
mkdir "$out"
export ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- LC_ALL=C
work=/opt/salami-build/phosh-hardened-mdss-icc-modclk-20261210/work
src=$work/kernel
obj=$work/kernel-build
scratch=$(mktemp -d /opt/salami-build/regression-modules.XXXXXXXX)
echo "$scratch"
reference=$repo/build/rpmh-boot-pack-20261212/guard-bcm-a-artifacts
git -C "$src" diff --binary HEAD | cmp - "$reference/installed-source.patch"
cmp "$reference/Module.symvers" "$obj/Module.symvers"
for name in src obj; do
    mkdir "$scratch/$name"-{ro,delta,work}
    mount --bind "${!name}" "$scratch/$name-ro"
    mount -o remount,bind,ro "$scratch/$name-ro"
    mount -t overlay overlay -o "lowerdir=$scratch/$name-ro,upperdir=$scratch/$name-delta,workdir=$scratch/$name-work" "${!name}"
done
field=drivers/gpu/drm/msm/msm_mdss.c
for patch in salami-mdss-probe-resume salami-mdss-icc-errors salami-mdss-runtime-hold; do
    git -C "$src" apply --reverse --include="$field" "$repo/patches/$patch.patch"
done
cmp "$src/$field" /opt/salami-build/phosh-mdss-handoff-20261210T011937Z/work/kernel/"$field"
iris=drivers/media/platform/qcom/iris/qcom-iris.ko
msm=drivers/gpu/drm/msm/msm.ko
build_pair() {
    local stage=$1 file f
    mkdir "$out/$stage"
    make -s -C "$src" O="$obj" ARCH=arm64 LOCALVERSION= -j8 modules
    cmp "$obj/.config" "$scratch/obj-ro/.config"
    cmp "$obj/Module.symvers" "$reference/Module.symvers"
    for file in "$msm" "$iris"; do
        f="$out/$stage/${file##*/}"
        aarch64-linux-gnu-strip --strip-debug -o "$f" "$obj/$file"
        sha256sum "$f"
        aarch64-linux-gnu-readelf -n "$f" | grep 'Build ID'
        modinfo -F vermagic "$f" | grep '^7.3.5-salami-phosh-adsp-rpmh-trial '
        modinfo -F depends "$f" | tr , '\n' | sort > "$f.depends"
        aarch64-linux-gnu-nm --undefined-only "$f" | awk '$1 == "U" {print $2}' | sort -u > "$f.imports"
        awk '{print $2}' "$reference/Module.symvers" | sort -u | comm -23 "$f.imports" - > "$f.unresolved"
        [[ ! -s "$f.unresolved" ]]
    done
}
build_pair reference
for file in "$msm" "$iris"; do
    f="reference/${file##*/}"
    h=$(awk -v path="usr/lib/modules/7.3.5-salami-phosh-adsp-rpmh-trial/kernel/$file" '$1==path && $5=="file" {print $6}' "$here/now.tsv")
    (cd "$out" && printf '%s  %s\n' "$h" "$f" | sha256sum -c -)
done
echo "PASS both reconstructed modules match the phone by SHA-256"
if [[ $# -eq 0 ]]; then exit 0; fi
for patch in "$@"; do
    patch=$(realpath -e "$patch")
    git -C "$src" apply --check "$patch"
    git -C "$src" apply "$patch"
    sha256sum "$patch" >> "$out/inputs.sha256"
done
build_pair candidate
for file in "$msm" "$iris"; do
    f=${file##*/}
    cmp "$out/reference/$f.depends" "$out/candidate/$f.depends"
    diff -u "$out/reference/$f.imports" "$out/candidate/$f.imports" > "$out/$f.imports.diff" || [[ $? == 1 ]]
done
git -C "$src" diff --binary HEAD > "$out/source-from-kernel-base.patch"
sha256sum -c "$out/inputs.sha256"
(cd "$out"; sha256sum reference/* candidate/* inputs.sha256 source-from-kernel-base.patch > SHA256SUMS)
echo "PASS ARM64 modules link with #4 exports and module dependencies"
