#!/usr/bin/env bash
set -euo pipefail
ulimit -c 0
export LC_ALL=C
here=$(cd -- "$(dirname -- "$0")" && pwd)
base=$(realpath -- "$1")
scratch=$(mktemp -d /opt/salami-build/rpmh-mm-guard-observe-verify.XXXXXXXX)
printf 'scratch=%s\n' "$scratch"
src=$scratch/src
artifact=$here/../ufs-installed-guard-20261211/artifacts
guard=$here/../../patches/salami-rpmh-mm-stall-guard.patch
diagnostic=$here/rpmh-mm-boot-guard-observe.patch

git init -q "$src"
git -C "$base" rev-parse --path-format=absolute --git-path objects > "$src/.git/objects/info/alternates"
git -C "$src" checkout -q --detach "$(cat "$artifact/kernel-base.commit")"
git -C "$src" apply --index "$artifact/candidate-full-source.patch"
git -C "$src" apply --check "$guard"
git -C "$src" apply "$guard"
cp "$src"/drivers/soc/qcom/{rpmh-rsc.c,rpmh.c} "$scratch/"
git -C "$src" apply --stat "$diagnostic"
git -C "$src" apply --check --whitespace=error "$diagnostic"
git -C "$src" apply "$diagnostic"
git -C "$src" diff --check
git -C "$src" apply --reverse --check "$diagnostic"
sha256sum "$artifact"/{candidate-full-source.patch,kernel.config} "$guard" "$diagnostic"

mkdir "$scratch/obj"
cp "$artifact/kernel.config" "$scratch/obj/.config"
make -C "$src" O="$scratch/obj" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig
cmp "$artifact/kernel.config" "$scratch/obj/.config"
make -C "$src" O="$scratch/obj" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- -j4 \
    drivers/soc/qcom/rpmh-rsc.o drivers/soc/qcom/rpmh.o
sha256sum "$scratch"/obj/drivers/soc/qcom/rpmh{,-rsc}.o
strings "$scratch"/obj/drivers/soc/qcom/rpmh-rsc.o | grep -xF salami_rpmh_mm_diag
strings "$scratch"/obj/drivers/soc/qcom/rpmh-rsc.o | grep -F 'MM boot diagnostic enabled'

python3 "$here/guard-observe-fixture.py" "$src" "$scratch" \
    "$here/../rpmh-stall-fix-20261212/fault-injection.c"
aarch64-linux-gnu-gcc -std=gnu11 -O2 -g -Wall -Wextra -Werror \
    -Wno-sign-compare -Wno-unused-parameter -static -I "$scratch" \
    "$scratch/guard-observe-test.c" -o "$scratch/guard-observe-test"
timeout 15s qemu-aarch64-static "$scratch/guard-observe-test"
