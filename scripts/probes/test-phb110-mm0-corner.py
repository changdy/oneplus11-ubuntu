#!/usr/bin/env python3
"""Check the lab I level mapping on ARM64 with the PHB110 command database.

Usage: test-phb110-mm0-corner.py KERNEL COMMAND_DB I_BUILD
Extract the real rpmhpd aggregation and corner writes. The genpd link and
the RPMh hardware are simulated, so the IRQ sequence must be verified separately.
"""
from pathlib import Path
import re
import runpy
import struct
import subprocess
import sys
import tempfile

lab = runpy.run_path(str(Path(__file__).with_name("test-phb110-lab.py")))
fn = lab["fn"]
PRE = r"""
#include <assert.h>
#include <stdbool.h>
#include <errno.h>
#include <stdio.h>
#include <stddef.h>
#define max(a,b) ((a)>(b)?(a):(b))
#define guard(type) (void)
static int rpmhpd_lock;
#define domain_to_rpmhpd(d) ((struct rpmhpd *)(d))
enum { RPMH_ACTIVE_ONLY_STATE, RPMH_WAKE_ONLY_STATE, RPMH_SLEEP_STATE };
struct generic_pm_domain { int unused; };
struct tcs_cmd { unsigned addr, data; };
struct rpmhpd {
    struct generic_pm_domain pd;
    struct rpmhpd *peer;
    void *dev;
    bool active_only, enabled, state_synced;
    unsigned addr, level[16], level_count, enable_corner, active_corner, corner;
};
static unsigned trace[3], count;
static bool wait, fail;
static int send(int state, const struct tcs_cmd *cmd, unsigned n, bool sync)
{
    assert(n == 1 && cmd->addr == 0x30080);
    if (state == RPMH_ACTIVE_ONLY_STATE) {
        count++;
        wait = sync;
        if (fail) return -ETIMEDOUT;
    } else assert(!sync);
    trace[state] = cmd->data;
    return 0;
}
#define rpmh_write(dev,s,c,n) send(s,c,n,true)
#define rpmh_write_async(dev,s,c,n) send(s,c,n,false)
"""
POST = r"""
int main(void)
{
    struct rpmhpd ao = {.active_only=true, .enable_corner=1};
    struct rpmhpd mm = {.peer=&ao, .enabled=true, .state_synced=true,
        .addr=0x30080, .level={LEVELS}, .level_count=6, .enable_corner=1,
        .active_corner=1};
    assert(!rpmhpd_set_performance_state(&mm.pd, RPMH_REGULATOR_LEVEL_NOM));
    assert(wait && count == 1 && mm.corner == 4);
    assert(trace[0] == 4 && trace[1] == 4 && trace[2] == 4);
    assert(!rpmhpd_set_performance_state(&mm.pd, 0));
    assert(!wait && count == 2 && mm.corner == 1);
    assert(trace[0] == 1 && trace[1] == 1 && trace[2] == 1);
    fail = true;
    assert(rpmhpd_set_performance_state(&mm.pd, 256) == -ETIMEDOUT);
    assert(wait && count == 3 && mm.corner == 1 && mm.active_corner == 1);
    fail = false;
    ao.enabled = true;
    ao.corner = 5;
    assert(!rpmhpd_set_performance_state(&mm.pd, 256));
    assert(wait && trace[0] == 5 && trace[1] == 5 && trace[2] == 4);
    assert(!rpmhpd_set_performance_state(&mm.pd, 0));
    assert(!wait && trace[0] == 5 && trace[1] == 5 && trace[2] == 1);
    puts("PASS MMCX NOM=4 synchronous, release to 1 asynchronous, timeout and higher peer");
}
"""


def main():
    if not __debug__:
        raise RuntimeError("Assertions required")
    kernel, db, pkg = map(Path, sys.argv[1:])
    subprocess.run(["sha256sum", "--quiet", "--strict", "-c", "SHA256SUMS"], cwd=pkg, check=True)
    cmd = db.read_text()
    entry, = re.findall(r"^0x30080: mmcx\.lvl \[(.*?)\]", cmd, re.M)
    levels = struct.unpack("<16H", bytes.fromhex(entry))
    assert levels[:6] == (0, 64, 128, 192, 256, 384) and not any(levels[6:])
    header = (kernel / "include/dt-bindings/power/qcom,rpmhpd.h").read_text()
    nom = re.search(r"^#define RPMH_REGULATOR_LEVEL_NOM\s+256$", header, re.M)[0]
    genpd = (pkg / "image-kernel-upper/drivers/pmdomain/core.c").read_text()
    assert "dev_pm_genpd_set_performance_state(dev, RPMH_REGULATOR_LEVEL_NOM)" in fn(
        genpd, "salami_mm0_domain_resume")
    assert "dev_pm_opp_xlate_performance_state" in fn(genpd, "genpd_xlate_performance_state")
    opp = (kernel / "drivers/opp/core.c").read_text()
    assert re.search(r"if \(!src_table \|\| !src_table->required_opp_count\)\s+return pstate;",
                     fn(opp, "dev_pm_opp_xlate_performance_state"))
    driver = (kernel / "drivers/pmdomain/qcom/rpmhpd.c").read_text()
    code = [PRE, nom]
    code += [fn(driver, name) for name in ("rpmhpd_send_corner", "to_active_sleep",
                                          "rpmhpd_aggregate_corner", "rpmhpd_set_performance_state")]
    code.append(POST.replace("LEVELS", ",".join(map(str, levels))))
    with tempfile.TemporaryDirectory() as td:
        lab["run"](Path(td), "corner", "\n".join(code), "I")


if __name__ == "__main__":
    main()
