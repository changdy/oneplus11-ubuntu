#!/usr/bin/env bash
# Standalone diagnostic or separate per-call TX format trial. No voice package change.
set -euo pipefail
umask 077
export LC_ALL=C
[[ $EUID == 0 && $# == 2 ]] || { echo "Usage: $0 BASE NEW_OUTPUT" >&2; exit 2; }
base=$(realpath -e "$1")
case ${SALAMI_VOICE_FORMAT_TRIAL:-0} in
    0) name=salami-voice-status; sources=(scripts/probes/salami-voice-status.{c,h}) ;;
    1) name=salami-voice-format; sources=(scripts/probes/salami-voice-format.c) ;;
    *) exit 2 ;;
esac
out=$(realpath -m "$2")
repo=$(cd "$(dirname "$0")/../.." && pwd)
work=/opt/salami-build/phosh-hardened-mdss-icc-modclk-20261210/work
[[ $base != "$work"* && $out != "$work"* && $out != "$base"* && $out != *[[:space:]]* ]]
obj=$base/work/kernel-build
(cd "$obj"; sha256sum --strict -c - <<'EOF'
599ab78e39e4fd8c20a34825c9e546bc283f5c1f694f1bb9a2f508385eadfc64  .config
13129c224b44c36da990d51ea29ad0d63ab640b6e14620888dc1872c7c1625dd  Module.symvers
150f4551fe3f8f3118772d75a348bcd9d00a5c18d18afddc25448b40973524d7  arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dtb
EOF
)
cc=$(aarch64-linux-gnu-gcc --version | sed -n '1p')
grep -Fx "CONFIG_CC_VERSION_TEXT=\"$cc\"" "$obj/.config"
grep -w 'gpr_free_port_sync' "$obj/Module.symvers"
mkdir "$out"
mkdir "$out/src"
(cd "$repo"
 sha256sum "${sources[@]}" scripts/peripherals/build-phb110-voice-status.sh > "$out/inputs.sha256"
 cp "${sources[@]}" "$out/src/"
 git rev-parse HEAD > "$out/repo-head"
)
echo "obj-m += $name.o" > "$out/src/Makefile"
unshare --mount --propagation private bash -eu -o pipefail -s -- "$base" "$work" "$out" <<'BUILD'
mount --bind "$1/work" "$2"
mount -o remount,bind,ro "$2"
make -C "$2/kernel" O="$2/kernel-build" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- \
    LOCALVERSION= M="$3/src" W=1 modules
BUILD
cd "$out"
ko=$name.ko
aarch64-linux-gnu-strip --strip-debug -o "$ko" "src/$ko"
[[ $(modinfo -F vermagic "$ko") == "$(modinfo -F vermagic "$obj/sound/soc/qcom/qdsp6/snd-q6apm.ko")" ]]
[[ -z $(modinfo -F depends "$ko") ]]
modinfo "$ko"
sha256sum "$ko" inputs.sha256 repo-head > SHA256SUMS
cat SHA256SUMS
