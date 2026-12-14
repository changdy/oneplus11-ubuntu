#!/usr/bin/env python3
"""Apply the increment to C, replay its ARM64 compile, and exercise its voter."""
from pathlib import Path
import hashlib
import os
import re
import shlex
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
BUILD = HERE.parent
WORK = Path("/opt/salami-build/phosh-hardened-mdss-icc-modclk-20261210/work")
C = Path("/opt/salami-build/ufs-installed-pack.FUjE5IQS")
REL = Path("drivers/interconnect/qcom/bcm-voter.c")
PATCH = HERE / "salami-mm-boot-continuity.patch"
C_BASE_PATCH = BUILD / "rpmh-boot-pack-20261212/mm-pair-c-artifacts/candidate-full-source.patch"


def run(args, **kwargs):
    subprocess.run(args, check=True, **kwargs)


def apply(source, patch, reverse=False):
    command = ["patch", "--quiet", "--batch", "--fuzz=0"]
    if reverse:
        command.append("--reverse")
    # Feed a single-file hunk so the rest of the kernel stays read-only.
    run([*command, str(source)], input=patch)


def extract(source, start):
    match = re.search(start + r".*?^\}", source, re.MULTILINE | re.DOTALL)
    if not match:
        raise ValueError(start)
    return match[0]


def generate_fixture(working_source, generated):
    cfg = (WORK / "kernel" / REL.parent / "icc-rpmh.h").read_text()
    src = working_source.read_text()
    declarations = re.search(r"static const u32 salami_mm_addrs\[\] = [^\n]+", src)[0]
    macros = "\n".join(re.findall(r"^#define (?:MAX_BCMS|MAX_VCD|MAX_BCM_PER_NODE)\b.*", cfg, re.M))
    types = [
        extract(cfg, rf"^struct {name} \{{") + ";"
        for name in ("bcm_db", "qcom_icc_node", "qcom_icc_bcm")
    ]
    types.append(extract(src, r"^struct bcm_voter \{").replace("struct mutex lock;", "int lock;") + ";")
    functions = ["static bool salami_mm_boot_floor;"]
    for name in (
        "cmp_vcd", "bcm_div", "bcm_aggregate_mask", "bcm_aggregate", "tcs_cmd_gen",
        "salami_mm_floor_apply", "salami_mm_floor_release",
        "salami_mm_floor_release_store", "salami_mm_floor_target", "tcs_list_gen",
        "qcom_icc_bcm_voter_add", "qcom_icc_bcm_voter_commit",
    ):
        functions.append(extract(src, rf"^[^#/\s][^\n;]*\b{name}\([^;{{}}]*?\)\n\{{"))
    generated.write_text("\n".join((declarations, macros, *types, *functions)))


def main():
    with tempfile.TemporaryDirectory(dir=HERE) as temporary:
        scratch = Path(temporary)
        source = scratch / REL.name
        text = C_BASE_PATCH.read_text()
        file_patch = re.search(
            rf"^diff --git a/{re.escape(str(REL))} b/[^\n]+\n(.*?)(?=^diff --git|\Z)",
            text, re.M | re.S,
        )[1]
        patch_bytes = file_patch.encode()

        original = (C / "src-upper" / REL).read_bytes()
        source.write_bytes(original)
        apply(source, patch_bytes, reverse=True)
        pristine = subprocess.check_output(
            ["git", "-C", str(WORK / "kernel"), "show", f"6a08d76244eb41e16e2a93fadf172b69879a3f67:{REL}"]
        )
        assert source.read_bytes() == pristine
        apply(source, patch_bytes)
        assert source.read_bytes() == original
        apply(source, PATCH.read_bytes())
        patched = source.read_bytes()
        apply(source, PATCH.read_bytes(), reverse=True)
        assert source.read_bytes() == original
        source.write_bytes(patched)
        print("PASS exact C baseline and increment forward/reverse with zero fuzz", flush=True)

        c_obj = C / "obj-upper"
        cmd_file = c_obj / REL.parent / ".bcm-voter.o.cmd"
        recorded = shlex.split(cmd_file.read_text().splitlines()[0].split(" := ", 1)[1])
        assert recorded[-1].endswith(str(REL)) and recorded[-3] == "-o"
        recorded[1] = f"-Wp,-MMD,{scratch}/bcm-voter.d"
        recorded[2:2] = [f"-I{c_obj}/include", f"-I{C}/src-upper/include", "-Werror"]
        recorded[-2:] = [str(scratch / "bcm-voter.o"), str(source)]
        env = {**os.environ, "TMPDIR": str(scratch)}
        run(recorded, cwd=WORK / "kernel-build", env=env)
        elf = subprocess.check_output(
            ["aarch64-linux-gnu-readelf", "-h", str(scratch / "bcm-voter.o")], text=True
        )
        assert "AArch64" in elf
        parameter = b"icc_bcm_voter.salami_mm_boot_floor\0"
        assert parameter in (scratch / "bcm-voter.o").read_bytes()
        print("PASS C Kbuild ARM64 BCM voter object, C generated config, no compiler warnings")
        print("PASS built-in parameter", parameter[:-1].decode())
        print(hashlib.sha256((scratch / "bcm-voter.o").read_bytes()).hexdigest(), "bcm-voter.o", flush=True)

        generate_fixture(source, scratch / "under-test.h")
        run(
            ["aarch64-linux-gnu-gcc", "-std=gnu11", "-O2", "-Wall", "-Wextra",
             "-Werror", "-Wno-unused-parameter", "-Wno-unused-function", "-Wno-unused-variable",
             "-Wno-sign-compare", "-Wno-pointer-sign",
             "-static", "-I", str(scratch), str(HERE / "fixture.c"),
             "-o", str(scratch / "fixture")],
            env=env,
        )
        run(["qemu-aarch64-static", str(scratch / "fixture")], env=env)


if __name__ == "__main__":
    main()
