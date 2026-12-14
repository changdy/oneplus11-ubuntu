#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
here=$(cd -- "$(dirname -- "$0")" && pwd)
scratch=$(cat "$here/isolated-source.txt")
artifact=$here/../rpmh-boot-pack-20261212/guard-bcm-a-artifacts
cd "$scratch/src"
for patch in "$here"/{iris-icc-confirmed-vote,salami-adreno-gmu-icc-error,salami-dwc3-resume-icc-error}.patch; do
    if ! git apply --reverse --check "$patch" 2>/dev/null; then
        git apply --check "$patch"
        git apply "$patch"
    fi
    git apply --reverse --check "$patch"
    scripts/checkpatch.pl --no-tree --no-signoff "$patch"
    sha256sum "$patch"
done
git diff --check
make -s O="$scratch/obj" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig
make O="$scratch/obj" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- W=1 -j8 \
    drivers/media/platform/qcom/iris/iris_resources.o \
    drivers/gpu/drm/msm/adreno/a6xx_gmu.o drivers/usb/dwc3/dwc3-qcom.o
cmp "$artifact/kernel.config" "$scratch/obj/.config"
for obj in drivers/media/platform/qcom/iris/iris_resources.o \
           drivers/gpu/drm/msm/adreno/a6xx_gmu.o drivers/usb/dwc3/dwc3-qcom.o; do
    file "$scratch/obj/$obj"
    sha256sum "$scratch/obj/$obj"
done
