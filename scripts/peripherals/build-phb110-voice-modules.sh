#!/usr/bin/env bash
# Build only the replaceable audio modules against the installed 2026-12-13 ABI.
set -euo pipefail
umask 077
export LC_ALL=C
[[ $EUID == 0 && $# == 3 ]] || { echo "Usage: $0 BASE REPAIRED_BUILD NEW_OUTPUT" >&2; exit 2; }
base=$(realpath -e "$1")
boot=$(realpath -e "$2")
out=$(realpath -m "$3")
repo=$(cd "$(dirname "$0")/../.." && pwd)
patches=(salami-voice-audioreach salami-voice-tx-logging)
case ${SALAMI_VOICE_SESSION_TRIAL:-0} in
    0) ;;
    1) patches+=(salami-voice-session) ;;
    *) echo 'Set SALAMI_VOICE_SESSION_TRIAL to 0 or 1.' >&2; exit 2 ;;
esac
case ${SALAMI_VOICE_UPLINK_TEST:-0} in
    0) ;;
    1)
        [[ ${SALAMI_VOICE_SESSION_TRIAL:-0} == 1 ]] || { echo 'Uplink test requires the paired VCPM trial.' >&2; exit 2; }
        patches+=(salami-voice-uplink-test) ;;
    *) echo 'Set SALAMI_VOICE_UPLINK_TEST to 0 or 1.' >&2; exit 2 ;;
esac
case ${SALAMI_VOICE_TX_DRIFT:-0} in
    0) ;;
    1)
        [[ ${SALAMI_VOICE_SESSION_TRIAL:-0} == 1 && ${SALAMI_VOICE_UPLINK_TEST:-0} == 0 ]] ||
            { echo 'TX drift requires the paired VCPM trial alone.' >&2; exit 2; }
        patches+=(salami-voice-drift) ;;
    with-txsrc3)
        # A/B against the validated PCM 3 transport, keeping its PCM layout.
        [[ ${SALAMI_VOICE_UPLINK_TEST:-0} == 1 ]] ||
            { echo 'with-txsrc3 requires the paired digital test source.' >&2; exit 2; }
        patches+=(salami-voice-drift) ;;
    *) echo 'Set SALAMI_VOICE_TX_DRIFT to 0, 1 or with-txsrc3.' >&2; exit 2 ;;
esac
case ${SALAMI_VOICE_RECOVERY_TRIAL:-0} in
    0) ;;
    1)
        patches+=(salami-voice-graph-guard salami-voice-cal-guard)
        if [[ ${SALAMI_VOICE_UPLINK_TEST:-0} == 1 ]]; then
            patches+=(salami-voice-graph-close-tx)
        else
            patches+=(salami-voice-graph-close)
        fi ;;
    *) echo 'Set SALAMI_VOICE_RECOVERY_TRIAL to 0 or 1.' >&2; exit 2 ;;
esac
patches+=(salami-voice-spf-ready)
work=/opt/salami-build/phosh-hardened-mdss-icc-modclk-20261210/work
for path in "$base" "$boot" "$out" "$repo"; do
    [[ $path != "$work"* && $path != *[,:]* ]]
done
(cd "$boot"; sha256sum --strict -c - <<'EOF'
cf08fba56d73bfd83775a9b5024257a1fdabde0c12818faf3844eca1898d2071  repaired/boot.img
642194e76141b0d49d696bd4f4acef56718d575f36fdf14d2edb83bfa4e03349  repaired/kernel.config
b8a10cc21830bf5674f8a650a6e151b1bf09da1849cf0c8d512700f5af374215  fixed.cpio
EOF
)
(cd "$base/work/kernel-build"; sha256sum --strict -c - <<'EOF'
599ab78e39e4fd8c20a34825c9e546bc283f5c1f694f1bb9a2f508385eadfc64  .config
13129c224b44c36da990d51ea29ad0d63ab640b6e14620888dc1872c7c1625dd  Module.symvers
150f4551fe3f8f3118772d75a348bcd9d00a5c18d18afddc25448b40973524d7  arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dtb
EOF
)
config() { sed -E '/^CONFIG_(CMDLINE|INITRAMFS_SOURCE)=/d' "$1"; }
diff -u <(config "$base/work/kernel-build/.config") <(config "$boot/repaired/kernel.config")
cc=$(aarch64-linux-gnu-gcc --version | sed -n '1p')
grep -Fx "CONFIG_CC_VERSION_TEXT=\"$cc\"" "$base/work/kernel-build/.config"
mkdir "$out"
mkdir -p "$out"/{view/{kernel,kernel-build,initramfs},stock,voice}
unshare --mount --propagation private bash -eu -o pipefail -s -- "$work" "$base" "$repo" "$out" "${patches[@]}" <<'BUILD'
work=$1 base=$2 repo=$3 out=$4
shift 4
export ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- KBUILD_BUILD_USER=root
KBUILD_BUILD_HOST=$(cat "$base/build-host")
export KBUILD_BUILD_HOST
mount --bind "$out/view" "$work"
mount --bind "$base/work/initramfs" "$work/initramfs"
mount -o remount,bind,ro "$work/initramfs"
for tree in kernel kernel-build; do
    mkdir "$out/$tree-"{upper,work}
    mount -t overlay overlay -o "lowerdir=$base/work/$tree,upperdir=$out/$tree-upper,workdir=$out/$tree-work" "$work/$tree"
done
src=$work/kernel
obj=$work/kernel-build
qdsp=sound/soc/qcom/qdsp6
[[ $(git -C "$src" rev-parse HEAD^{tree}) == 96b2b129a6d82954c843d89fb82fee214516cb0b ]]
git -C "$src" diff --binary --abbrev=9 HEAD > "$out/base.patch"
(cd "$out"; echo '0f954f11cf27723c44ce7b6f93ac9ddc1724d32b8a23fcfd707624a54614b342  base.patch' | sha256sum -c -)
git -C "$src" apply -R "$repo/patches/salami-q6apm-spf-ready.patch"
git -C "$src" diff --exit-code HEAD -- "$qdsp"
for patch in "$@"; do
    git -C "$src" apply "$repo/patches/$patch.patch"
done
make -C "$src" O="$obj" ARCH=arm64 LOCALVERSION= -j"${JOBS:-8}" modules
cmp "$base/work/kernel-build/.config" "$obj/.config"
cp "$obj/Module.symvers" "$out/"
for name in snd-q6apm q6apm-dai q6apm-lpass-dais q6prm q6prm-clocks snd-q6dsp-common; do
    f=$name.ko
    aarch64-linux-gnu-strip --strip-debug -o "$out/stock/$f" "$base/work/kernel-build/$qdsp/$f"
    aarch64-linux-gnu-strip --strip-debug -o "$out/voice/$f" "$obj/$qdsp/$f"
    for attr in vermagic name; do
        [[ $(modinfo -F "$attr" "$out/stock/$f") == "$(modinfo -F "$attr" "$out/voice/$f")" ]]
    done
    printf '%s depends: %s -> %s\n' "$f" "$(modinfo -F depends "$out/stock/$f")" "$(modinfo -F depends "$out/voice/$f")"
done
# Changes to exported symbols must stay inside the voice modules.
for table in "$base/work/kernel-build/Module.symvers" "$obj/Module.symvers"; do
    awk -F '\t' '$3 !~ /^sound\/soc\/qcom\/qdsp6\/(snd-q6apm|q6apm-dai|q6apm-lpass-dais)$/' "$table" | sort > "$out/abi.current"
    if [[ -f $out/abi.base ]]; then cmp "$out/abi.base" "$out/abi.current"; else mv "$out/abi.current" "$out/abi.base"; fi
done
(cd "$out"; sha256sum stock/*.ko voice/*.ko Module.symvers > SHA256SUMS)
BUILD
(cd "$repo"
 for patch in "${patches[@]}"; do sha256sum "patches/$patch.patch"; done
 sha256sum scripts/peripherals/build-phb110-voice-modules.sh
) > "$out/inputs.sha256"
cp "$boot/repaired/kernel.config" "$out/"
cat "$out/SHA256SUMS"
