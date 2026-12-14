#!/usr/bin/env bash
set -euo pipefail
umask 077
if [[ ${1:-} != --private-mounts ]]; then
    exec unshare --mount --propagation private bash "$0" --private-mounts "$@"
fi
shift
[[ $# == 1 && $EUID == 0 ]]
out=$(realpath -m "$1")
[[ ! -e $out ]]
capture=$(cd -- "$(dirname -- "$0")" && pwd)
project=$(cd -- "$capture/../.." && pwd)
base=/opt/salami-build/phosh-hardened-mdss-icc-modclk-20261210
validated=/opt/salami-build/black-screen-20261210-wqhd-stock-startup
layout=/opt/salami-build/ufs-ro-trial-20261205c/artifacts/ufs-layout
target=$base/work/kernel-package
package=linux-image-7.3.5-salami-phosh-adsp-rpmh-trial.deb
scratch=$(mktemp -d /opt/salami-build/mdss-only.XXXXXXXX)
cleanup() {
    umount "$target" 2>/dev/null || :
    rm -rf -- "$scratch"
}
trap cleanup EXIT
(cd "$validated" && sha256sum -c --strict --quiet SHA256SUMS)
git -C "$base/work/kernel" apply --reverse --check "$project/patches/sm8550-mdss-smmu-handoff.patch"
cp "$validated/$package" "$scratch/"
(cd "$scratch" && sha256sum "$package" > SHA256SUMS)
mount --bind "$scratch" "$target"
SALAMI_TRIAL_RESET=8min bash "$project/scripts/build-rpmh-ram-trial.sh" "$base" "$layout" "$out"
cmp "$out/salami.dtb" "$validated/salami.dtb"
cmp "$out/kernel.config" "$validated/kernel.config"
for file in "$package" panel-samsung-amb670yf07-iris7.ko msm.ko; do
    install -m 0600 "$validated/$file" "$out/$file"
done
(
    cd "$out"
    sha256sum "$package" panel-samsung-amb670yf07-iris7.ko msm.ko >> SHA256SUMS
    sha256sum -c --strict --quiet SHA256SUMS
)
