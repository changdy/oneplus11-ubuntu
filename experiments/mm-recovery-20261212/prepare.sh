#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
here=$(cd -- "$(dirname -- "$0")" && pwd)
artifact=$here/../rpmh-boot-pack-20261212/guard-bcm-a-artifacts
base=/opt/salami-build/phosh-hardened-mdss-icc-modclk-20261210/work/kernel
scratch=$(mktemp -d /opt/salami-build/mm-recovery-20261212.XXXXXXXX)
printf '%s\n' "$scratch" | tee "$here/isolated-source.txt"
src=$scratch/src
git init -q "$src"
printf '%s\n' "$base/.git/objects" > "$src/.git/objects/info/alternates"
git -C "$src" checkout -q --detach "$(cat "$artifact/kernel-base.commit")"
git -C "$src" apply --index "$artifact/candidate-full-source.patch"
git -C "$src" -c user.name='Salami offline' -c user.email='salami@example.invalid' commit -qm 'guard-bcm-a candidate snapshot'
mkdir "$scratch/obj"
cp "$artifact/kernel.config" "$scratch/obj/.config"
sha256sum "$artifact"/{candidate-full-source.patch,kernel.config,salami.dtb}
