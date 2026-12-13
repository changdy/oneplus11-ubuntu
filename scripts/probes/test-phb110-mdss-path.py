#!/usr/bin/env python3
"""Compare D and G from the actual MDSS suspend callback down to RPMh batches.

Run on a Linux host with pristine kernel sources, both built lab outputs and
the PHB110 command database dump. All file edits are in a temporary directory.
The RPMh transport, power domains, IRQs and other consumers are simulated.
"""
import hashlib
from pathlib import Path
import re
import runpy
import shutil
import struct
import subprocess as sp
import sys
import tempfile

HERE = Path(__file__).resolve().parent
LAB = runpy.run_path(str(HERE / "test-phb110-lab.py"))
fn = LAB["fn"]
extract = LAB["GEN"]["extract"]
QCOM = Path("drivers/interconnect/qcom")
ROUTES = {
    "data": "qnm_mdp qns_mem_noc_hf qnm_mnoc_hf qns_llcc llcc_mc ebi",
    "regs": "chm_apps qns_gem_noc_cnoc qnm_gemnoc_cnoc qss_cfg qsm_cfg qhs_display_cfg",
    "cpu": "chm_apps qns_llcc",
}


def topology(kernel, db):
    source = (kernel / QCOM / "sm8550.c").read_text()
    # Pull widths, memberships, enable masks and keepalive rules from SM8550,
    # not from a generic Qualcomm example. Keep all members, including idle ones.
    resources = []
    # Some endpoints such as qnm_mdp have no BCM of their own.
    nodes = {node for path in ROUTES.values() for node in path.split()}
    names = ("mm0", "sh0", "sh1", "mc0", "acv", "cn0", "cn1")
    for name in names:
        block = extract(source, rf"^static struct qcom_icc_bcm bcm_{name} =")
        nodes.update(re.findall(r"&(\w+)", block))
        entry, = re.findall(rf"^(0x\w+): {name.upper()} \[(.*?)\]", db, re.M)
        addr, raw = entry
        unit, width, vcd, _ = struct.unpack("<IHBB", bytes.fromhex(raw))
        # ACV is a bitmask vote in this table and has no bandwidth divisor.
        assert unit and (width or (name == "acv" and ".enable_mask = 0x8" in block))
        if name == "cn1":
            assert (addr, vcd) == ("0x50020", 5) and ".nodes = { &qhs_display_cfg }" in block
        init = f"= {{ .addr={addr}, .vote_scale=1000, .aux_data={{{unit},{width},{vcd},0}},"
        resources.append(block.replace("= {", init, 1) + ";")
    code = []
    for node in sorted(nodes):
        decl = extract(source, rf"^static struct qcom_icc_node {node} =")
        ch, width = (int(re.search(r"\."+k+r" = (\d+)", decl)[1]) for k in ("channels", "buswidth"))
        code.append(f"static struct qcom_icc_node {node}={{.channels={ch},.buswidth={width}}};")
    code.append("static struct qcom_icc_node *fabric[]={&" + ",&".join(sorted(nodes)) + "};")
    for route, names_in_path in ROUTES.items():
        members = names_in_path.split()
        for a, b in zip(members, members[1:]):
            assert re.search(r"&" + b + r"\b", extract(source, rf"^static struct qcom_icc_node {a} ="))
        code.append(f"static struct qcom_icc_node *{route}_route[]={{&" + ",&".join(members) + "};")
    code.extend(resources)
    code.append("static struct qcom_icc_bcm *resources[]={&bcm_" + ",&bcm_".join(names) + "};")
    return "\n".join(code)


def assemble(tmp, kernel, pkg, label, db):
    sp.run(["sha256sum", "--quiet", "--strict", "-c", "SHA256SUMS"], cwd=pkg, check=True)
    assert hashlib.sha256((pkg / "salami.dtb").read_bytes()).hexdigest() == (
        "150f4551fe3f8f3118772d75a348bcd9d00a5c18d18afddc25448b40973524d7")
    fixture = LAB["voter_fixture"](tmp, kernel, pkg, label).split("static struct bcm_voter voter;")[0]
    assert fixture.count("active_writes++;") == 1
    fixture = fixture.replace("static void deliver(", RECORD + "\nstatic void deliver(")
    fixture = fixture.replace("active_writes++;", "record_batch(cmd,n); active_writes++;")
    # Model a second possible overlap in the existing preflight stub.
    fixture = fixture.replace("if (!blocked)", "if (!blocked && !blocked_cn1)")
    fixture = fixture.replace("if (cmds[i].addr == 0x50030 || cmds[i].addr == 0x50034)",
                              "if (blocked_cn1 ? cmds[i].addr == 0x50020 : "
                              "(cmds[i].addr == 0x50030 || cmds[i].addr == 0x50034))")
    fixture = "static int blocked_cn1;\n" + fixture
    # Recreate the Salami error-propagation change from the pristine
    # source and the lab's aggregate kernel diff.
    driver = QCOM / "icc-rpmh.c"
    (tmp / QCOM).mkdir(parents=True)
    shutil.copyfile(kernel / driver, tmp / driver)
    sp.run(["git", "apply", "--include=" + str(driver), str(pkg / "kernel.patch")], cwd=tmp, check=True)
    drv = (tmp / driver).read_text()
    core = (pkg / "image-kernel-upper/drivers/interconnect/core.c").read_text()
    code = [fixture, ICC, topology(kernel, db)]
    code += [fn(drv, f) for f in ("qcom_icc_pre_aggregate", "qcom_icc_aggregate", "qcom_icc_set")]
    code += [fn(core, f) for f in ("aggregate_requests", "apply_constraints", "icc_set_bw")]
    gpu = pkg / "modules-kernel-upper/drivers/gpu/drm/msm"
    mdss = (gpu / "msm_mdss.c").read_text()
    assert '"qcom,sm8550-mdss", .data = &data_57k' in mdss
    assert ".reg_bus_bw = 57000" in extract(mdss, r"^static const struct msm_mdss_data data_57k =")
    mock = LAB["MDSS_MOCK"]
    clock = mock[mock.index("static int clk_bulk_prepare_enable"):]
    code += [MDSS, clock, re.search(r"^#define MIN_IB_BW.*$", mdss, re.M)[0],
             fn((gpu / "msm_drv.h").read_text(), "msm_mdss_is_salami")]
    code += [fn(mdss, f) for f in ("msm_mdss_enable", "msm_mdss_disable",
                                  "mdss_runtime_resume", "mdss_runtime_suspend")]
    code.append((HERE / "test-phb110-mdss-path.c").read_text())
    return "\n".join(code)


RECORD = r"""
struct submission { unsigned count; struct tcs_cmd cmd[MAX_RPMH_PAYLOAD]; };
static struct submission sent[16];
static void record_batch(const struct tcs_cmd *cmd, unsigned n)
{
    assert(active_writes < ARRAY_SIZE(sent));
    sent[active_writes].count = n;
    memcpy(sent[active_writes].cmd, cmd, n * sizeof(*cmd));
}
"""

ICC = r"""
#define max_t(t,a,b) max((t)(a),(t)(b))
#define WARN_ON(c) (c)
#define IS_ERR(p) 0
#define pr_debug(...) ((void)0)
#define trace_icc_set_bw(...) ((void)0)
#define trace_icc_set_bw_end(...) ((void)0)
#define hlist_for_each_entry(r,head,member) for (r=*(head);r;r=r->next)
struct icc_req {
    struct icc_node *node;
    struct icc_req *next;
    struct device *dev;
    bool enabled;
    u32 avg_bw, peak_bw, tag;
};
struct icc_path { int num_nodes; struct icc_req reqs[6]; };
struct icc_node {
    struct icc_provider *provider;
    void *data;
    u32 avg_bw, peak_bw, init_avg, init_peak;
    struct icc_req *req_list;
};
struct icc_provider {
    void (*pre_aggregate)(struct icc_node *);
    int (*aggregate)(struct icc_node *,u32,u32,u32,u32 *,u32 *);
    int (*set)(struct icc_node *,struct icc_node *);
    int inter_set;
};
struct qcom_icc_provider {struct icc_provider p; struct bcm_voter *voter;};
#define to_qcom_provider(ptr) container_of(ptr,struct qcom_icc_provider,p)
static int icc_bw_lock;
static struct device display;
#define dev_name(d) ((d)==&display ? "ae00000.display-subsystem" : "other")
"""

MDSS = r"""
#define __maybe_unused
#define DBG(...) ((void)0)
#define dev_err(...) ((void)0)
#define dev_err_ratelimited(...) (++reports)
#define dev_warn_ratelimited(...) (++warnings)
#define Bps_to_icc(x) ((x)/1000)
#define REG_MDSS_HW_VERSION 0
#define MDSS_HW_VER(m,n,p) ((m)<<28)
#define of_device_is_compatible(np,x) (!strcmp(x,"qcom,sm8550-mdss"))
struct msm_mdss {
    struct device *dev;
    bool kms_ready,is_mdp5;
    int num_mdp_paths,num_clocks,clocks,mmio;
    struct icc_path *mdp_path[2], *reg_bus_path;
    u32 reg_bus_bw;
    const void *mdss_data;
};
static int reports, warnings, clock_fail, clock_on, clock_off, read_attempts;
"""


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("Keep validation enabled")
    kernel, database, d, g = (Path(s).resolve() for s in sys.argv[1:])
    for label, pkg in (("D", d), ("G", g)):
        with tempfile.TemporaryDirectory() as raw:
            td = Path(raw)
            print("Testing", label, flush=True)
            src = assemble(td, kernel, pkg, label, database.read_text())
            LAB["run"](td, "paths", src, label)
