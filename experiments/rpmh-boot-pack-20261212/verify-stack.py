"""Replay packaged source and run both PHB110 ARM64 fixtures with the observer on."""
from pathlib import Path
from subprocess import check_output, run
from tempfile import TemporaryDirectory
import shutil
import sys

here = Path(__file__).resolve().parent
repo = here.parents[1]
linux = Path("/opt/salami-build/phosh-hardened-mdss-icc-modclk-20261210/work/kernel")
guard = here.parent / "rpmh-stall-fix-20261212"
diag = here.parent / "rpmh-mm-boot-20261212"
art = Path(sys.argv[1]).resolve()
paths = ["drivers/soc/qcom/" + p for p in ["rpmh.c", "rpmh-rsc.c", "rpmh-internal.h"]]
paths += ["drivers/interconnect/qcom/" + p for p in ["icc-rpmh.c", "icc-rpmh.h", "bcm-voter.c"]]
paths += ["drivers/interconnect/core.c", "include/soc/qcom/rpmh.h"]


def once(text, before, after):
    if text.count(before) != 1:
        raise ValueError(before)
    return text.replace(before, after)


def section(text, start, end):
    i = text.index(start)
    return text[i:text.index(end, i)]


def test(tmp, fixture):
    run(["aarch64-linux-gnu-gcc", "-std=gnu11", "-Wall", "-Wextra", "-Werror",
         "-Wno-sign-compare", "-Wno-unused-parameter", "-Wno-pointer-sign",
         "-Wno-unused-function", "-O2", "-static", "-I", guard,
         fixture + ".c", "-o", fixture], check=True, cwd=tmp)
    run(["qemu-aarch64-static", "./" + fixture], cwd=tmp, check=True, timeout=15)


def verify(tmp):
    run(["sha256sum", "--strict", "--quiet", "-c", "SHA256SUMS"], check=True, cwd=art)
    run(["sha256sum", "--strict", "-c", art / "extra.sha256"], check=True, cwd=repo)
    commit = (art / "kernel-base.commit").read_text().strip()
    src = tmp / "src"
    for rel in paths:
        dest = src / rel
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_bytes(check_output(["git", "show", commit + ":" + rel], cwd=linux))
    run(["git", "apply", *["--include=" + p for p in paths],
         art / "candidate-full-source.patch"], cwd=src, check=True)
    rsc = src / "drivers/soc/qcom"
    observer = here / "guard-observe-a-observe.patch"
    run(["git", "apply", "--reverse", observer], cwd=src, check=True)
    for f in ["rpmh.c", "rpmh-rsc.c"]:
        shutil.copyfile(rsc / f, tmp / f)
    run(["git", "apply", observer], cwd=src, check=True)
    run([sys.executable, diag / "guard-observe-fixture.py", src, tmp,
         guard / "fault-injection.c"], check=True)
    test(tmp, "guard-observe-test")
    run([sys.executable, guard / "bcm-review-extract.py", src, tmp, guard, "incremental"], check=True)

    # Combine the two sets of mocks, leaving all kernel functions intact.
    fixture = (tmp / "guard-observe-test.c").read_text()
    mocks = section(fixture, "#define __ro_after_init", '#include "rpmh-under-test.h"')
    mocks = mocks.replace(section(mocks, "static bool of_machine_is_compatible", "static void *devm_kzalloc"), "")
    mocks = mocks.replace("static bool salami = true;", "")
    c = (tmp / "bcm-review.c").read_text()
    c = "#include <stdarg.h>\n" + c
    c = once(c, "RSC_DRV_CONTROL, RSC_DRV_CMD_ENABLE", "RSC_DRV_CONTROL, RSC_DRV_STATUS, RSC_DRV_CMD_ENABLE")
    c = once(c, "struct rsc_drv {\n", "struct rsc_drv {\nstruct mm_boot_diag *mm_boot;\nconst char *name;\nint id;\n")
    c = once(c, '#include "rpmh-under-test.h"', mocks + '#include "rpmh-under-test.h"')
    (tmp / "bcm-review.c").write_text(c)
    h = tmp / "rpmh-under-test.h"
    helper = section((rsc / "rpmh-rsc.c").read_text(), "/* Observe active multimedia votes",
                     "/**\n * __tcs_set_trigger")
    pos = h.read_text().index("__tcs_set_trigger(")
    code = h.read_text()
    start = code.rindex("\n\n", 0, pos) + 2
    h.write_text(code[:start] + helper + code[start:])
    cases = (guard / "bcm-review-cases.h").read_text()
    cases = once(cases, "reset_bcm(true, addr);", """reset_bcm(true, addr);
    controller.name = "apps_rsc";
    controller.id = 2;
    diag_log[0] = 0;
    assert(!setup("1"));
    mm_boot_probe(&controller);
    assert(controller.mm_boot && strstr(diag_log, "MM boot diagnostic enabled"));""")
    cases = once(cases, "log_at_start = amc_errors;", """log_at_start = amc_errors;
    char marker[64];
    snprintf(marker, sizeof(marker), "guarded_addr=%#x", addr);
    assert(strstr(diag_log, marker));
    size_t logged = strlen(diag_log);""")
    cases = once(cases, "cached_after = pending_low_power_batches();",
                 "assert(strlen(diag_log) == logged);\n    cached_after = pending_low_power_batches();")
    cases = once(cases, "retire_bcm(gpu);", """retire_bcm(gpu);
    free(controller.mm_boot);
    controller.mm_boot = NULL;
    printf("PASS observer enabled for %#x, captured initial conflict, no repeat snapshots\\n", addr);""")
    (tmp / "bcm-review-cases.h").write_text(cases)
    test(tmp, "bcm-review")


with TemporaryDirectory(prefix="salami-stack-", dir="/tmp") as folder:
    verify(Path(folder))
