#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
cd -- "$(dirname -- "$0")"
work=${1:-/opt/salami-build/phosh-hardened-mdss-icc-modclk-20261210/work}
pair=${2:-/opt/salami-build/ufs-installed-pack.K8IbG6d7}
python3 prepare.py "$work/kernel" "$pair/src-upper"
export TMPDIR=$PWD/generated
python3 build-objects.py "$work/kernel-build" "$pair/obj-upper"
python3 extract.py
aarch64-linux-gnu-gcc -std=gnu11 -O2 -g -Wall -Wextra -Werror \
    -Wno-sign-compare -Wno-unused-parameter -Wno-unused-variable -static \
    -I "$TMPDIR" fault-injection.c -o "$TMPDIR/fault-injection"
timeout 15s qemu-aarch64-static "$TMPDIR/fault-injection"
sha256sum salami-rpmh-mm-late-probe-retry.patch objects/rpmh{,-rsc}.o
