#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
ulimit -c 0
here=$(cd -- "$(dirname -- "$0")" && pwd)
origin=${1:-/opt/salami-build/phosh-hardened-mdss-icc-modclk-20261210/work/kernel}
artifact=$here/../../rpmh-boot-pack-20261212/mm-pair-a-artifacts
scratch=$(mktemp -d /opt/salami-build/rpmh-mm-probe-fix-verify.XXXXXXXX)
src=$scratch/src
file=drivers/soc/qcom/rpmh-rsc.c
printf 'scratch=%s\n' "$scratch"
git init -q "$src"
git -C "$origin" rev-parse --path-format=absolute --git-path objects > "$src/.git/objects/info/alternates"
git -C "$src" checkout -q --detach "$(cat "$artifact/kernel-base.commit")"
git -C "$src" apply --index "$artifact/candidate-full-source.patch"
cp "$src/$file" "$scratch/before.c"
git -C "$src" apply --check --whitespace=error "$here/fix.patch"
git -C "$src" apply "$here/fix.patch"
git -C "$src" diff --check
test "$(git -C "$src" diff --name-only)" = "$file"
git -C "$src" apply --reverse --check "$here/fix.patch"
sha256sum "$artifact"/{candidate-full-source.patch,kernel.config} "$here/fix.patch"

python3 - "$src/$file" "$scratch" <<'PY'
from pathlib import Path
import re
import sys

after, scratch = map(Path, sys.argv[1:])
before = (scratch / "before.c").read_text()
after = after.read_text()
probe = "static int rpmh_rsc_probe(struct platform_device *pdev)"
assignment = "\tdrv->dev = &pdev->dev;\n"
allocate = "\tdrv = devm_kzalloc(&pdev->dev, sizeof(*drv), GFP_KERNEL);\n\tif (!drv)\n\t\treturn -ENOMEM;\n\n"
assert before.count(assignment) == after.count(assignment) == 1
assert before.index("mm_boot_probe(drv);") < before.index(assignment)
assert after.index(allocate) < after.index(assignment) < after.index("mm_boot_probe(drv);")
assert after == before.replace(assignment, "").replace(allocate, allocate + assignment + "\n")
print("PASS exact diff: only the device backpointer moves, ahead of the existing diagnostic call")


def block(text, start, end):
    begin = text.index(start)
    return text[begin:text.index(end, begin)]


def function(text, name):
    return block(text, name, "\n}\n") + "\n}\n"


for name, source in (("before", before), ("after", after)):
    constants = re.findall(
        r"^#define (?:RSC_DRV_ID|MAJOR_VER_MASK|MAJOR_VER_SHIFT|MINOR_VER_MASK|MINOR_VER_SHIFT|"
        r"DRV_HW_SOLVER_MASK|DRV_HW_SOLVER_SHIFT|DRV_NUM_TCS_MASK|DRV_NUM_TCS_SHIFT|"
        r"DRV_NCPT_MASK|DRV_NCPT_SHIFT)\s+[^\n]+", source, re.M
    )
    assert len(constants) == 11
    layout = block(source, "enum {\n\tRSC_DRV_TCS_OFFSET", "/* DRV HW Solver")
    offsets = block(source, "static u32 rpmh_rsc_reg_offset_ver_2_7[]",
                    "static inline void __iomem *\ntcs_cmd_addr")
    diag_defs = block(source, "enum mm_boot_resource {", "static bool mm_boot_target")
    functions = (
        "static u32 read_tcs_reg(",
        "static bool salami_mm_guard_enabled(",
        "static void mm_boot_probe(",
        "static int rpmh_probe_tcs_config(",
        probe,
    )
    d = scratch / name
    d.mkdir()
    (d / "probe-under-test.h").write_text(
        "\n".join(constants + [layout, offsets, diag_defs] + [function(source, f) for f in functions])
    )
PY

for mode in before after; do
    aarch64-linux-gnu-gcc -std=gnu11 -O2 -Wall -Wextra -Werror \
        -Wno-sign-compare -Wno-unused-parameter -static \
        -I "$scratch/$mode" -I "$src/include" "$here/probe-test.c" -o "$scratch/$mode/test"
    timeout 15s qemu-aarch64-static "$scratch/$mode/test" "$mode"
done

mkdir "$scratch/obj"
cp "$artifact/kernel.config" "$scratch/obj/.config"
make -C "$src" O="$scratch/obj" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig
cmp "$artifact/kernel.config" "$scratch/obj/.config"
make -j4 -C "$src" O="$scratch/obj" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- \
    drivers/soc/qcom/rpmh-rsc.o
sha256sum "$scratch/obj/drivers/soc/qcom/rpmh-rsc.o"
