#!/usr/bin/env bash
# Prepare one standard PHB110 call stack with the offline recovery fixes.
# Run inside scripts/probes/with-phb110-gcc.sh, on a Linux filesystem.
set -euo pipefail
umask 077
[[ $# == 4 && $EUID == 0 ]] || {
    echo "Usage: $0 BASE REPAIRED ARM64_ROOT NEW_OUTPUT" >&2
    exit 2
}
base=$(realpath -e "$1")
repaired=$(realpath -e "$2")
rootfs=$(realpath -e "$3")
out=$(realpath -m "$4")
[[ $out != /tmp/* && $out != *[[:space:],:=]* ]]
for src in "$base" "$repaired" "$rootfs"; do [[ "$out/" != "$src/"* ]]; done
cd "$(dirname "$0")/../.."
export LC_ALL=C TZ=Asia/Shanghai SOURCE_DATE_EPOCH=1797292800
unset SALAMI_VOICE_SESSION_TRIAL SALAMI_VOICE_TX_DRIFT SALAMI_VOICE_UPLINK_TEST
mkdir "$out"
SALAMI_VOICE_RECOVERY_TRIAL=1 bash scripts/peripherals/build-phb110-voice-modules.sh \
    "$base" "$repaired" "$out/modules"
# The unstripped module's DWARF paths contribute to the final GNU build ID.
# Normalize at compile time. Retain the real build ID in the distributed .ko.
KCFLAGS="-fdebug-prefix-map=$out/format/src=/salami/voice-format" \
    SALAMI_VOICE_FORMAT_TRIAL=1 bash scripts/peripherals/build-phb110-voice-status.sh \
    "$base" "$out/format"
bash scripts/peripherals/package-phb110-voice.sh "$out/modules" "$rootfs" "$out/base"
bash scripts/peripherals/package-voice-handoff.sh "$out/handoff"
bash scripts/peripherals/package-voice-uplink.sh "$out/format" "$out/uplink"
for part in modules format base handoff uplink; do
    (cd "$out/$part"; sha256sum --strict --quiet -c SHA256SUMS)
done
sha256sum scripts/peripherals/build-phb110-usb-voice-inputs.sh > "$out/inputs.sha256"
(cd "$out"; sha256sum {modules,format,base,handoff,uplink}/SHA256SUMS inputs.sha256 > SHA256SUMS)
echo "Verified standard PHB110 voice, handoff, uplink and TX format module"
