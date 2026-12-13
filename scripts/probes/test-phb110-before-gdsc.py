#!/usr/bin/env python3
"""Run P's real genpd/MDSS/ICC resume in ARM64 user mode with injected hardware results."""
from pathlib import Path
import runpy
import subprocess as sp
import sys
import tempfile

HERE = Path(__file__).resolve().parent
SPLIT = runpy.run_path(str(HERE / "test-phb110-mm0-split.py"))
fn = SPLIT["fn"]


def assemble(td, kernel, pkg, db, log):
    src = SPLIT["generate"](td, kernel, pkg, "P", db, log).split("int main(int argc, char **argv)")[0]
    src = src.replace("struct device { void *data; };",
                      "struct device { void *data; struct {int runtime_status, is_prepared;} power; };")
    src = src.replace("struct icc_path { int num_nodes;", "struct icc_path { const char *name; int num_nodes;")
    src = src.replace("static int icc_bw_lock;", "static int icc_bw_lock, domain_lock;")
    src = src.replace("mutex_lock(&icc_bw_lock);", "assert(!domain_lock); mutex_lock(&icc_bw_lock);")
    assert "static void begin(void)" in src and "int main(" not in src
    drv = pkg / "image-kernel-upper/drivers"
    pd = (drv / "pmdomain/core.c").read_text()
    icc = (drv / "interconnect/core.c").read_text()
    resume = fn(pd, "genpd_runtime_resume")
    functions = "\n".join(fn(icc, n) for n in
                          ("salami_mm0_match", "salami_mm0_before_gdsc", "salami_mm0_cancel_gdsc"))
    assert "salami_mm0_" not in fn(pd, "genpd_runtime_suspend")
    assert "genpd_unlock(genpd);" in resume and resume.count("genpd_power_on(genpd, 0)") == 1
    assert "salami_mm0_before_gdsc(dev, &early)" in resume
    # Use the exact dynamic endpoint names seen in the previous field dump.
    assert 'kasprintf(GFP_KERNEL, "%s-%s"' in icc and '"%s@%s"' in icc
    body = (HERE / "test-phb110-before-gdsc.c").read_text()
    return src + body.replace("/* EARLY */", functions).replace("/* GENPD */", resume)


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("Assertions required")
    k, pkg, db, g, idle = (Path(s).resolve() for s in sys.argv[1:])
    assert all(name in idle.read_text() for name in ("qnm_mdp@1780000.interconnect", "ebi@interconnect-1"))
    with tempfile.TemporaryDirectory() as raw:
        td = Path(raw)
        code = assemble(td, k, pkg, db.read_text(), g.read_text())
        exe = td / "before-gdsc"
        sp.run(["aarch64-linux-gnu-gcc", "-O2", "-static", "-std=gnu11", "-Werror",
                "-Wno-pointer-sign", "-DLAB_P", "-DLAB_H", "-x", "c", "-", "-I", td, "-o", exe],
               input=code, text=True, check=True)
        for mode in ("normal", "pre-memory", "pre-mm0", "power", "start", "recheck", "reg", "clock",
                     "power-release", "other", "busy", "no-path", "already-on", "prepared", "manual", "raced"):
            print(mode, flush=True)
            out = sp.check_output(["qemu-aarch64-static", exe, mode], text=True)
            print(out.splitlines()[-1], flush=True)
