#!/usr/bin/env bash
# Produce the exact reference tree for the installed PHB110 independently of
# the original work directory. Build-time Git commits are local to the clone.
set -euo pipefail
umask 077
if [[ $# != 2 ]]; then
    echo 'Usage: prepare-phb110-source.sh LINUX_PERPETUA_GIT NEW_DIRECTORY' >&2
    exit 2
fi
repo=$(cd -- "$(dirname -- "$0")/.." && pwd)
ref=${SALAMI_REFERENCE:-$repo/references/oneplus11-mainline-linux}
base=f2941a66b02ad4e71ca2b219368bac57c8bf8c50
out=$(realpath -m -- "$2")
mkdir -m 0700 -- "$out"
src=$out/kernel
stage=$out/reference
mkdir "$stage"
git -C "$ref" archive f0dde104e823232dd484c0087749482767492068 kernel tools patches | tar -x -C "$stage"
git clone --quiet --no-checkout --no-hardlinks "$(realpath -e -- "$1")" "$src"
git -C "$src" checkout -q --detach "$base"
# Reconstruct the config fragment committed by the December 10 reference
# port. The actual Kbuild .config is extracted from the approved #4 image.
args=()
for option in USB_UAS QCOM_PMIC_GLINK UCSI_PMIC_GLINK BATTERY_QCOM_BATTMGR \
    QCOM_Q6V5_PAS QCOM_SYSMON RPMSG_QCOM_GLINK_SMEM QRTR QRTR_SMD QCOM_PD_MAPPER \
    DRM DRM_KMS_HELPER TYPEC TYPEC_UCSI PSTORE PSTORE_CONSOLE DETECT_HUNG_TASK \
    EXT4_FS INPUT_UINPUT PSTORE_RAM PSTORE_PMSG SOFTLOCKUP_DETECTOR WQ_WATCHDOG \
    SM_DISPCC_8550 SM_GPUCC_8550; do
    args+=(--enable "$option")
done
"$src/scripts/config" --file "$stage/kernel/kernel.config" "${args[@]}" \
    --module EROFS_FS --enable BT_LE --module SND_SOC_TFA987X
patch --batch --forward -d "$stage" -p1 < "$repo/patches/phosh-torch-name.patch"
sh "$stage/tools/apply-kernel-patches.sh" "$src"
[[ $(git -C "$src" rev-parse HEAD^{tree}) == 96b2b129a6d82954c843d89fb82fee214516cb0b ]]
echo 'PHB110 port tree verified'
