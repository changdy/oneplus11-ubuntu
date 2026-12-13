#!/usr/bin/env python3
"""Exercise the mm-boot voter on ARM64 using a prepared Linux 7.3.5 tree.

Pass a kernel source directory, either unmodified or built with mm-boot.
Only temporary copies are patched. The fixture mocks RPMh and device tree
inputs, and tests the real voter functions without accessing a phone.
"""

import argparse
from pathlib import Path
import platform
import re
import subprocess
import tempfile


HERE = Path(__file__).resolve().parent
PATCHES = HERE.parents[1] / "patches"
VOTER = Path("drivers/interconnect/qcom/bcm-voter.c")


def extract(source, start):
    match = re.search(start + r".*?^\}", source, re.MULTILINE | re.DOTALL)
    if not match:
        raise ValueError(f"Unexpected kernel source near {start}")
    return match[0]


def generate_header(source, config, extra=()):
    constants = re.findall(
        r"^#define (?:MAX_BCMS|MAX_VCD|MAX_BCM_PER_NODE)\b.*", config, re.MULTILINE
    )
    declarations = [
        extract(config, rf"^struct {name} \{{") + ";"
        for name in ("bcm_db", "qcom_icc_node", "qcom_icc_bcm")
    ]
    voter = extract(source, r"^struct bcm_voter \{").replace("struct mutex lock;", "int lock;")
    declarations.append(voter + ";")
    declarations.append(re.search(r"static const u32 salami_mm_addrs\[\] = [^\n]+", source)[0])
    declarations.append("static bool salami_mm_boot_floor;")
    for name in (
        "cmp_vcd", "bcm_div", "bcm_aggregate_mask", "bcm_aggregate", "tcs_cmd_gen",
        "salami_mm_floor_apply", "salami_mm_floor_release",
        "salami_mm_floor_release_store", "salami_mm_floor_target", "tcs_list_gen",
        "qcom_icc_bcm_voter_add", *extra, "qcom_icc_bcm_voter_commit",
    ):
        declarations.append(extract(source, rf"^[^#/\s][^\n;]*\b{name}\([^;{{}}]*?\)\n\{{"))
    return "\n".join(constants + declarations) + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("kernel", type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as tmp:
        scratch = Path(tmp)
        src = scratch / VOTER
        src.parent.mkdir(parents=True)
        src.write_bytes((args.kernel / VOTER).read_bytes())
        for marker, patch in (
            ("rpmh_active_batch_stalled(", "salami-rpmh-bcm-stall-preflight.patch"),
            ("salami_mm_floor_apply(", "salami-mm-boot-continuity.patch"),
        ):
            if marker not in src.read_text():
                subprocess.run(
                    ["git", "apply", "--whitespace=error", f"--include={VOTER}", PATCHES / patch],
                    cwd=scratch, check=True,
                )
        config = (args.kernel / VOTER.parent / "icc-rpmh.h").read_text()
        (scratch / "under-test.h").write_text(generate_header(src.read_text(), config))
        native = platform.machine() == "aarch64"
        exe = scratch / "voter-test"
        subprocess.run([
            "gcc" if native else "aarch64-linux-gnu-gcc", "-std=gnu11", "-O2",
            "-Wall", "-Wextra", "-Werror", "-Wno-unused-parameter",
            "-Wno-unused-function", "-Wno-unused-variable", "-Wno-sign-compare",
            "-Wno-pointer-sign", "-static", "-I", scratch, HERE / "test-salami-mm-boot.c",
            "-o", exe,
        ], check=True)
        subprocess.run([exe] if native else ["qemu-aarch64-static", exe], check=True)


if __name__ == "__main__":
    main()
