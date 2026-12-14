#!/bin/bash
# Exercise the real userdata packer's CPIO path with the matched object metadata.
set -eu
umask 077
here=$PWD/build/mm-recovery-20261213
lab=/opt/salami-build/mm-recovery-20261213
src=/opt/salami-build/phosh-hardened-mdss-icc-modclk-20261210/work
base=$lab/builder
mkdir -p "$base/work/kernel-build"/{arch/arm64/boot/dts/qcom,drivers/phy/qualcomm,include/config}
obj=$base/work/kernel-build
ln -s "$src/kernel-package" "$base/work/"
ln -s "$src/initramfs" "$base/work/"
cp "$src/kernel-build/include/config/kernel.release" "$obj/include/config/"
cp "$src/kernel-build/drivers/phy/qualcomm/phy-qcom-qmp-ufs.ko" "$obj/drivers/phy/qualcomm/"
cp "$here/mm1/salami.dtb" "$obj/arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dtb"
cp "$here/mm1/Module.symvers" "$obj/"
cp "$here/mm1/kernel.config" "$obj/.config"
sed -e '/^cp -a --reflink/,$d' -e 's/^project=.*/project=$PWD/' scripts/build-userdata-boot.sh > "$base/assemble"
cat >>"$base/assemble" <<'END'
cp "$scratch/userdata.cpio" "$out"
END
boot() {
    bash "$base/assemble" "$base" "$here/mm1/ufs-layout" phb110-ubuntu-userdata-20261205T050700Z "$base/$1.cpio"
}
unset SALAMI_MM_IRIS_V3 SALAMI_MM_DRIVERS SALAMI_IRIS_UDEV_ROOT
boot default
cpio -i --quiet --to-stdout bin/userdata-root < "$base/default.cpio" | cmp - scripts/initramfs/userdata-root.sh
if cpio -it --quiet < "$base/default.cpio" | grep -q 'etc/boot-'; then exit 12; fi
echo 'PASS default handoff unchanged and no extra drivers'
export SALAMI_MM_IRIS_V3=$PWD/build/regression-20261212/iris-installed/package-v3
if boot only-v3; then exit 13; fi
export SALAMI_MM_DRIVERS=$PWD/build/regression-20261212/pair-mdss-1/candidate
if SALAMI_IRIS_UDEV_ROOT=/ boot collision; then exit 14; fi
echo 'PASS partial input and duplicate rule rejected'
boot mm
cpio -i --quiet --to-stdout bin/userdata-root < "$base/mm.cpio" | cmp - "$here/mm1/userdata-root.sh"
for f in msm.ko qcom-iris.ko; do
    cpio -i --quiet --to-stdout "etc/boot-$f" < "$base/mm.cpio" | cmp - "$SALAMI_MM_DRIVERS/$f"
done
echo 'PASS same handoff and two exact modules in CPIO from scripts/build-userdata-boot.sh'
