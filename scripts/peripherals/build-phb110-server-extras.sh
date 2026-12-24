#!/usr/bin/env bash
# Rebuild the transient audio and reset modules against the server configuration.
set -euo pipefail
umask 077
[[ $EUID == 0 && $# == 5 ]] || { echo "Usage: $0 BASE GUARD MODULES VOICE_INPUTS NEW_OUTPUT" >&2; exit 2; }
repo=$(cd "$(dirname "$0")/../.." && pwd)
base=$(realpath -e "$1")
guard=$(realpath -e "$2")
mods=$(realpath -e "$3")
voice=$(realpath -e "$4")
out=$(realpath -m "$5")
work=/opt/salami-build/phosh-hardened-mdss-icc-modclk-20261210/work
for p in "$base" "$guard" "$mods" "$voice" "$out" "$repo"; do
    [[ $p != "$work"* && $p != *[,:]* ]]
done
cd "$repo"
export LC_ALL=C TZ=Asia/Shanghai ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-
(cd "$mods"; sha256sum --strict --quiet -c SHA256SUMS tree.sha256)
cmp config/phosh-server.config "$mods/server.config"
(cd "$voice"; sha256sum --strict --quiet -c SHA256SUMS)
sha256sum --strict --quiet -c "$mods/inputs.sha256" "$voice/modules/inputs.sha256" "$voice/format/inputs.sha256"
mkdir "$out"
mkdir -p "$out"/{view/{kernel,kernel-build,initramfs},src,voice}
(sha256sum scripts/peripherals/build-phb110-server-extras.sh patches/salami-q6apm-spf-ready.patch \
    patches/salami-voice-spf-ready.patch \
    scripts/initramfs/salami-trial-reset.c scripts/probes/salami-voice-format.c
 cat "$mods/inputs.sha256" "$voice/modules/inputs.sha256" "$voice/format/inputs.sha256") > "$out/inputs.sha256"
cp "$mods/SHA256SUMS" "$out/modules.sha256"
unshare --mount --propagation private bash -euo pipefail -s -- "$repo" "$work" "$base" "$guard" "$mods" "$voice" "$out" <<'BUILD'
repo=$1 work=$2 base=$3 guard=$4 mods=$5 voice=$6 out=$7
mount --bind "$out/view" "$work"
mount --bind "$base/work/initramfs" "$work/initramfs"
mount -o remount,bind,ro "$work/initramfs"
for tree in kernel kernel-build; do
    mkdir "$out/$tree-"{upper,work}
    mount -t overlay overlay -o "lowerdir=$mods/$tree-upper:$guard/modules-$tree-upper:$base/work/$tree,upperdir=$out/$tree-upper,workdir=$out/$tree-work" "$work/$tree"
done
src=$work/kernel obj=$work/kernel-build
export KBUILD_BUILD_USER=root
KBUILD_BUILD_HOST=$(cat "$base/build-host")
export KBUILD_BUILD_HOST
cmp "$mods/kernel.config" "$obj/.config"
cmp "$mods/Module.symvers" "$obj/Module.symvers"
git -C "$src" diff --binary --abbrev=9 HEAD | cmp - "$mods/lab-modules.patch"
kmake() { make -s -C "$src" O="$obj" LOCALVERSION= -j"${JOBS:-6}" "$@" modules; }
cp scripts/{initramfs/salami-trial-reset.c,probes/salami-voice-format.c} "$out/src/"
printf '%s\n' 'obj-m += salami-voice-format.o salami-trial-reset.o' > "$out/src/Kbuild"
KCFLAGS="-fdebug-prefix-map=$out/src=/salami/voice-format" kmake M="$out/src"
for name in salami-voice-format salami-trial-reset; do
    aarch64-linux-gnu-strip --strip-debug -o "$out/$name.ko" "$out/src/$name.ko"
done
[[ -z $(modinfo -F depends "$out/salami-trial-reset.ko") ]]
git -C "$src" apply -R "$repo/patches/salami-q6apm-spf-ready.patch"
git -C "$src" diff --exit-code HEAD -- sound/soc/qcom/qdsp6
for patch in audioreach tx-logging graph-guard cal-guard graph-close spf-ready; do
    git -C "$src" apply "$repo/patches/salami-voice-$patch.patch"
done
kmake
cmp "$mods/kernel.config" "$obj/.config"
abi() { awk -F '\t' '$3 !~ /^sound\/soc\/qcom\/qdsp6\/(snd-q6apm|q6apm-dai|q6apm-lpass-dais)$/' "$1" | sort; }
diff -u <(abi "$mods/Module.symvers") <(abi "$obj/Module.symvers")
for name in snd-q6apm q6apm-dai q6apm-lpass-dais q6prm; do
    aarch64-linux-gnu-strip --strip-debug -o "$out/voice/$name.ko" "$obj/sound/soc/qcom/qdsp6/$name.ko"
    for field in name depends vermagic; do
        [[ $(modinfo -F "$field" "$out/voice/$name.ko") == "$(modinfo -F "$field" "$voice/modules/voice/$name.ko")" ]]
    done
done
cp "$obj/Module.symvers" "$out/"
BUILD
sha256sum --strict --quiet -c "$out/inputs.sha256"
(cd "$out"; sha256sum inputs.sha256 modules.sha256 Module.symvers *.ko voice/*.ko > SHA256SUMS; cat SHA256SUMS)
