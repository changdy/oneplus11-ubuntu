#!/usr/bin/env bash
# Build the F display pair and the full netfilter module set at their original paths.
set -euo pipefail
umask 077
if [[ $EUID != 0 || ( $# != 3 && ( $# != 4 || $4 != --server ) ) ]]; then
    echo "Usage as Linux root: $0 BASE GUARD NEW_OUTPUT [--server]" >&2
    exit 2
fi
repo=$(cd "$(dirname "$0")/../.." && pwd)
base=$(realpath -e "$1")
guard=$(realpath -e "$2")
out=$(realpath -m "$3")
work=/opt/salami-build/phosh-hardened-mdss-icc-modclk-20261210/work
for p in "$base" "$guard" "$out" "$repo"; do
    [[ $p != "$work"* && $p != /tmp/* && $p != *[,:]* ]]
done
[[ $out != "$base"* && $out != "$guard"* ]]
cd "$repo"
export LC_ALL=C TZ=Asia/Shanghai ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-
(cd "$guard"
 echo '150bb71216ae0cf533a55db1f98c6703f35b08fb3425773e3fbca38ea89d844c  SHA256SUMS' | sha256sum -c -
 sha256sum -c --strict --quiet SHA256SUMS)
(cd "$base/work/kernel-build"
 sha256sum -c - <<'SUMS'
599ab78e39e4fd8c20a34825c9e546bc283f5c1f694f1bb9a2f508385eadfc64  .config
13129c224b44c36da990d51ea29ad0d63ab640b6e14620888dc1872c7c1625dd  Module.symvers
SUMS
)
mkdir "$out"
mkdir "$out"/{view,modules,tmp}
mkdir "$out"/view/{kernel,kernel-build,initramfs}
sha256sum scripts/peripherals/build-phb110-full-modules.sh config/docker-netfilter.config \
    patches/{salami-mm-history,salami-mdss-checked-resume,salami-msm-checked-commit}.patch > "$out/inputs.sha256"
if [[ ${4:-} == --server ]]; then
    sha256sum config/phosh-server.config >> "$out/inputs.sha256"
    cp config/phosh-server.config "$out/server.config"
fi
unshare --mount --propagation private bash -euo pipefail -s -- "$repo" "$work" "$base" "$guard" "$out" <<'BUILD'
repo=$1 work=$2 base=$3 guard=$4 out=$5
mount --bind "$out/view" "$work"
mount --bind "$base/work/initramfs" "$work/initramfs"
mount -o remount,bind,ro "$work/initramfs"
mount --bind "$out/tmp" /tmp
for name in kernel kernel-build; do
    mkdir "$out/$name-"{upper,work}
    mount -t overlay overlay \
        -o "lowerdir=$guard/modules-$name-upper:$base/work/$name,upperdir=$out/$name-upper,workdir=$out/$name-work" "$work/$name"
done
src=$work/kernel
obj=$work/kernel-build
export KBUILD_BUILD_USER=root
KBUILD_BUILD_HOST=$(cat "$base/build-host")
[[ $KBUILD_BUILD_HOST =~ ^[a-zA-Z0-9.-]+$ ]]
export KBUILD_BUILD_HOST
unset KBUILD_BUILD_TIMESTAMP KBUILD_BUILD_VERSION
grep -Fxq "CONFIG_CC_VERSION_TEXT=\"$(aarch64-linux-gnu-gcc --version | sed -n '1p')\"" "$obj/.config"
[[ $(git -C "$src" rev-parse HEAD^{tree}) == 96b2b129a6d82954c843d89fb82fee214516cb0b ]]
git -C "$src" diff --binary --abbrev=9 HEAD | cmp - "$guard/modules.patch"
for patch in salami-mm-history salami-mdss-checked-resume salami-msm-checked-commit; do
    git -C "$src" apply "$repo/patches/$patch.patch"
done
git -C "$src" add -N -- include/soc/qcom/salami-mm.h
git -C "$src" diff --binary --abbrev=9 HEAD > "$out/lab-modules.patch"
(cd "$out"; echo '7b7b8917c5aee577e3f2d86673355e65c52f4c81cd72fc10323f5d56fb7597e5  lab-modules.patch' | sha256sum -c -)
fragments=("$repo/config/docker-netfilter.config")
if [[ -e $out/server.config ]]; then fragments+=("$out/server.config"); fi
(cd "$obj"; "$src/scripts/kconfig/merge_config.sh" -m .config "${fragments[@]}")
kmake() { make -s -C "$src" O="$obj" LOCALVERSION= -j"${JOBS:-8}" "$@"; }
kmake olddefconfig
grep -hE '^(CONFIG_|# CONFIG_.* is not set$)' "${fragments[@]}" | sort -u > "$out/wanted"
grep -Fxf "$out/wanted" "$obj/.config" | sort | cmp - "$out/wanted"
cp "$obj/.config" "$out/kernel.config"
kmake vmlinux
kmake modules
cmp "$out/kernel.config" "$obj/.config"
kmake INSTALL_MOD_PATH="$out/root" INSTALL_MOD_STRIP=1 DEPMOD=true modules_install
release=$(<"$obj/include/config/kernel.release")
[[ $release == 7.3.5-salami-phosh-adsp-rpmh-trial ]]
dir=$out/root/lib/modules/$release
unlink "$dir/build"
depmod -b "$out/root" -e -F "$obj/System.map" "$release" 2> "$out/depmod.log"
test ! -s "$out/depmod.log"
cp "$obj/Module.symvers" "$out/"
cp "$dir"/kernel/{drivers/gpu/drm/msm/msm.ko,drivers/media/platform/qcom/iris/qcom-iris.ko} "$out/modules/"
(cd "$out"; sha256sum modules/*.ko)
BUILD
sha256sum -c --strict --quiet "$out/inputs.sha256"
(cd "$out"
 find root -type f -print0 | sort -z | xargs -0 sha256sum > tree.sha256
 sha256sum inputs.sha256 kernel.config Module.symvers lab-modules.patch modules/*.ko tree.sha256 > SHA256SUMS
 if [[ -f server.config ]]; then sha256sum server.config >> SHA256SUMS; fi)
