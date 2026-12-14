#!/bin/bash
# Inspect already built F and local vendor sources, without a connected device.
set -euo pipefail
f=${1:?pass final-F directory}
dtc=${2:?pass Linux dtc path}
ref=references/oneplus11-android15
p="$ref/android_kernel_modules_and_devicetree_oneplus_sm8550/vendor/qcom"
disp="$p/proprietary/display-devicetree/display/kalama-sde.dtsi"
power="$p/opensource/display-drivers/msm/sde_power_handle.c"
bcm="$ref/android_kernel_oneplus_sm8550/drivers/interconnect/qcom/kalama.c"
mdss="$f/modules-kernel-upper/drivers/gpu/drm/msm/msm_mdss.c"
echo 'F device tree and driver'
sha256sum "$f/salami.dtb" "$mdss"
"$dtc" -qqq -I dtb -O dts "$f/salami.dtb" | awk '
/display-subsystem@ae00000 \{/ {on=1}
on && /display-controller@/ {on=0}
on && /interconnect|power-domains|compatible|status/ {print}
'
grep -nE 'MIN_IB_BW|icc_set_bw|clk_bulk_prepare_enable|clk_bulk_disable_unprepare' "$mdss"
echo 'PHB110 Android 15 .860 reference only'
sha256sum "$disp" "$power" "$bcm"
nl -ba "$disp" | sed -n '155,158p;171,175p;216,225p;245,250p'
nl -ba "$power" | sed -n '494,498p;877,882p;890,891p;897p;904p;910p;924,938p'
nl -ba "$bcm" | sed -n '2138,2144p;2260,2265p'
