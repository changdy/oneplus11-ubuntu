#!/usr/bin/env python3
"""Exercise G/H from MDSS to BCM with one simulated stalled TCS, ARM64/QEMU.

Arguments: pristine kernel, PHB110 command-db dump, G and H rebuild directories,
G failure log, optional I through O rebuilds. CPU is a synthetic client of the actual SM8550 path. Neither
hardware completions, timing, nor voltage domains can be verified here.
"""
from pathlib import Path
import re
import runpy
import subprocess as sp
import sys
import tempfile

HERE = Path(__file__).resolve().parent
PATHS = runpy.run_path(str(HERE / "test-phb110-mdss-path.py"))
fn = PATHS["fn"]

SLOT = r"""
#define FIELD_GET(mask, val) (((val) & (mask)) >> __builtin_ctzl(mask))
#define for_each_set_bit(slot, map, n) for (slot=0; slot<(n); slot++) if ((map)&BIT(slot))
struct tcs_request { const struct tcs_cmd *cmds; unsigned num_cmds; };
static struct tcs_request req;
#define get_req_from_tcs(drv, slot) (&req)
static int fail_at;
"""

PREFLIGHT = r"""
static bool rpmh_active_batch_stalled(struct device *dev, const struct tcs_cmd *cmds, size_t n)
{
    struct rsc_drv drv = {.tcs_stalled = late_count ? 1 : 0};
    req = (struct tcs_request){late, late_count};
    return batch_overlaps_stalled(&drv, cmds, n);
}
"""


def generate(td, kernel, pkg, label, db, log):
    code = PATHS["assemble"](td, kernel, pkg, label, db).split("static void cycle(")[0]
    rsc = (pkg / "image-kernel-upper/drivers/soc/qcom/rpmh-rsc.c").read_text()
    cmd = (kernel / "drivers/soc/qcom/cmd-db.c").read_text()
    header = (kernel / "include/soc/qcom/cmd-db.h").read_text()
    helpers = [SLOT, "#define CMD_DB_HW_VRM " + re.search(r"CMD_DB_HW_VRM\s*=\s*(\d+)", header)[1]]
    helpers += re.findall(r"^#define (?:SLAVE_ID|VRM_ADDR)\(addr\).*", cmd, re.M)
    helpers += [fn(cmd, "cmd_db_match_resource_addr"), fn(rsc, "batch_overlaps_stalled"), PREFLIGHT]
    rows = re.findall(r"MM boot requested cmd=(\d+) addr=(0x\w+) data=(0x\w+) rr=(\d+)", log)
    assert [int(i) for i, *_ in rows] == list(range(5))
    assert "Salami MM stall: TCS=0 addr=0x50030" in log
    helpers.append("static struct tcs_cmd captured[] = {")
    for _, addr, data, wait in rows:
        helpers.append(f"{{.addr={addr},.data={data},.wait={wait}}},")
    helpers.append("};")
    code = code[:code.index("static bool rpmh_active_batch_stalled")] + code[code.index("static void rpmh_invalidate"):]
    code = code.replace("*mm_boot;};", "*mm_boot; unsigned long tcs_stalled;};")
    code = code.replace("static void deliver(", "\n".join(helpers) + "\nstatic void deliver(")
    assert code.count("if (active_result) {") == 1
    code = code.replace("if (active_result) {", "if (active_writes == fail_at) {")
    code = code.replace("return active_result;", "return -ETIMEDOUT;")
    assert code.count("low_power_writes++;") == 2
    code = code.replace("low_power_writes++;", r"""
        low_power_writes++;
        printf("bucket=%d n=%u\n", state, n);
        for (unsigned j=0; j<n; j++)
            printf("%05x=%08x/%d\n", cmd[j].addr,cmd[j].data,cmd[j].wait);
    """)
    if label in ("I", "K"):
        core = (pkg / "image-kernel-upper/drivers/pmdomain/core.c").read_text()
        resume = fn(core, "genpd_runtime_resume")
        assert resume.index("genpd_unlock(genpd)") < resume.index("genpd_start_dev(") < resume.index(
            "salami_mm0_domain_resume(genpd, dev)") < resume.index("goto err_stop")
        assert "salami_mm0_domain_resume" not in fn(core, "genpd_runtime_suspend")
        code = code.replace("struct device { void *data; };",
                            "struct device { void *data; struct {int runtime_status;} power; };")
        power = (HERE / "test-phb110-mm0-domain.c").read_text()
        level = (kernel / "include/dt-bindings/power/qcom,rpmhpd.h").read_text()
        nom = re.search(r"^#define RPMH_REGULATOR_LEVEL_NOM\s+256$", level, re.M)[0]
        code += nom + "\n" + power.replace("/* GENPD */", fn(core, "salami_mm0_domain_resume"))
    return code + (HERE / "test-phb110-mm0-split.c").read_text()


def main():
    if not __debug__:
        raise RuntimeError("Assertions required")
    kernel, db, g, h, log, *extra = (Path(s).resolve() for s in sys.argv[1:])
    assert len(extra) <= 7
    for label, pkg in zip("GHIJKLMNO", (g, h, *extra)):
        with tempfile.TemporaryDirectory() as raw:
            td = Path(raw)
            src = generate(td, kernel, pkg, label, db.read_text(), log.read_text())
            exe = td / "split"
            sp.run(["aarch64-linux-gnu-gcc", "-O2", "-static", "-std=gnu11", "-Werror",
                    "-Wno-pointer-sign", "-DLAB_" + label, "-x", "c", "-", "-I", td,
                    "-o", exe], input=src, text=True, check=True)
            modes = ["normal", "stall", "memory", "peer", "manual", "blocked", "shape", "withdraw"]
            if label in ("I", "K"):
                modes += ["raise", "drop", "both", "domain"]
            if label in ("J", "K", "L"):
                modes.append("settle")
            if label in ("N", "O"):
                modes += ["start", "stop", "occupied", "mm1-stalled"]
            for mode in modes:
                print(label, mode, flush=True)
                result = sp.check_output(["qemu-aarch64-static", exe, mode])
                if mode == "normal":
                    if label == "G":
                        reference = result
                    else:
                        assert reference == result and b"bucket=1" in result and b"bucket=2" in result
                else:
                    for line in result.decode().splitlines():
                        if line.startswith("PASS"):
                            print(line, flush=True)
    print("PASS", "/".join("GHIJKLMNO"[:2+len(extra)]),
          "steady words, flags and low-power payloads match after normalizing boundaries")
    if len(extra) >= 2:
        print("PASS J separate 0x60000bb2, restore 0x600001df, faults at each submission")
    if len(extra) >= 4:
        print("PASS L transient X=1 0x60004bb2, restore 0x600001df, faults at each submission")


if __name__ == "__main__":
    main()
