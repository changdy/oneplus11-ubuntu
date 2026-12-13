#!/usr/bin/env bash
# Recreate the original PHB110 build paths in a private mount namespace.
# No previous compiler output, installed modules or phone access required.
set -euo pipefail
umask 077
export LC_ALL=C TZ=Asia/Shanghai
if [[ $# != 3 || $EUID != 0 ]]; then
    echo 'Usage (Linux root): rebuild-phb110-base.sh SALAMI_KERNEL_GIT OLD_BOOT_IMG NEW_DIRECTORY' >&2
    exit 2
fi
repo=$(cd -- "$(dirname -- "$0")/.." && pwd)
kernel=$(realpath -e -- "$1")
boot=$(realpath -e -- "$2")
out=$(realpath -m -- "$3")
work=/opt/salami-build/phosh-hardened-mdss-icc-modclk-20261210/work
[[ $out != "$work" && $out != "$work/"* && $repo != "$work/"* ]]
mkdir -m 0700 -- "$out"
printf '%s  %s\n' 258aa4ad2c94a1ada036c9422b91acc6243639c0ccc3e90c02246b15ef62a18b "$boot" | sha256sum -c -
# HEAD is the port after the reference patch series and the canonical DTS sync.
# git am timestamps can change the commit ID. Check the complete file tree.
tree=96b2b129a6d82954c843d89fb82fee214516cb0b
[[ $(git -C "$kernel" rev-parse HEAD^{tree}) == "$tree" ]]
mkdir "$out/work"
git clone --quiet --no-hardlinks --no-checkout "$kernel" "$out/work/kernel"
src=$out/work/kernel
git -C "$src" checkout -q --detach HEAD
[[ $(git -C "$src" rev-parse HEAD^{tree}) == "$tree" ]]
for patch in salami-torch-enable-rollback sm8550-mdss-smmu-handoff salami-ipa-gsi-irq-lock \
    salami-rpmh-tcs salami-rpmh-irq-drain salami-rpmh-request-lifetime salami-rpmh-bounded-claim \
    salami-mdss-runtime-hold salami-mdss-icc-errors salami-mdss-probe-resume \
    salami-q6apm-spf-ready adsp-early-drm-kms; do
    git -C "$src" apply "$repo/patches/$patch.patch"
done
git -C "$src" diff --binary --abbrev=9 HEAD > "$out/base.patch"
(cd "$out"; echo '0f954f11cf27723c44ce7b6f93ac9ddc1724d32b8a23fcfd707624a54614b342  base.patch' | sha256sum -c -)
"$src/scripts/extract-ikconfig" "$boot" > "$out/installed.config"
(cd "$out"; echo 'e0e790b4aea15eb3a0121d65952a8e38cde3d0fd0de465813f6ab95a8e76328c  installed.config' | sha256sum -c -)
mkdir "$out/work/"{initramfs,kernel-build}
python3 "$repo/scripts/phb110-initramfs.py" extract "$boot" "$out/stock.cpio" > "$out/build-host"
# The first link is only used to build the original object tree. The exact
# installed archive replaces this path at the subsequent userdata link.
cp "$out/stock.cpio" "$out/work/initramfs/firstboot.cpio"
sed "s|^CONFIG_INITRAMFS_SOURCE=.*|CONFIG_INITRAMFS_SOURCE=\"$work/initramfs/firstboot.cpio\"|" \
    "$out/installed.config" > "$out/work/kernel-build/.config"
(cd "$out/work/kernel-build"; echo '599ab78e39e4fd8c20a34825c9e546bc283f5c1f694f1bb9a2f508385eadfc64  .config' | sha256sum -c -)
mkdir -p "$work"
unshare --mount --propagation private bash -eu -o pipefail -s -- "$work" "$out" <<'BUILD'
work=$1
out=$2
mount --bind "$out/work" "$work"
export ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-
export KBUILD_BUILD_USER=root
KBUILD_BUILD_HOST=$(cat "$out/build-host")
[[ $KBUILD_BUILD_HOST =~ ^[a-zA-Z0-9.-]+$ ]]
export KBUILD_BUILD_HOST
unset KBUILD_BUILD_TIMESTAMP KBUILD_BUILD_VERSION
obj=$work/kernel-build
args=(-C "$work/kernel" O="$obj" ARCH=arm64 LOCALVERSION=)
make "${args[@]}" olddefconfig
make "${args[@]}" -j"${JOBS:-10}" Image qcom/sm8550-oneplus-salami.dtb modules
cd "$obj"
sha256sum -c - <<'SUMS'
599ab78e39e4fd8c20a34825c9e546bc283f5c1f694f1bb9a2f508385eadfc64  .config
13129c224b44c36da990d51ea29ad0d63ab640b6e14620888dc1872c7c1625dd  Module.symvers
150f4551fe3f8f3118772d75a348bcd9d00a5c18d18afddc25448b40973524d7  arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dtb
SUMS
echo 'PHB110 base compiled'
BUILD
