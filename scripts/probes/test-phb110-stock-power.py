#!/usr/bin/env python3
"""Run .831 SDE callbacks in ARM64 user mode. No device access or register emulation."""
from pathlib import Path
import hashlib
import re
import runpy
import subprocess as sp
import sys
import tempfile

HERE = Path(__file__).resolve().parent
fn = runpy.run_path(str(HERE / "test-phb110-lab.py"))["fn"]
FILES = {
    "msm_drv.c": "a32ab6abe6785de68e4c02cbf8ef63a22e89797f19b04a91166f407237975d72",
    "sde_power_handle.c": "6babdadf2e3d400b23403a42856d70b3e8e2705c2be81f81b796e048e045c9c5",
    "sde_power_handle.h": "b6afb1f1be3d11e9264aca18fe38be9dbe1aaf55c49126556c3a78689fc68e89",
    "sde_rsc.c": "81def65562c00701042a1a65570e4a92ec9956bce694a8de6fe7a4e4f68ae601",
    "sde_rsc_hw_v3.c": "d26ee58bbcaa2c35384a3de85a25c5f5d49b2dec7bae83bbd7015169fff319d3",
    "kalama-sde.dtsi": "1a295cc3d860413464e6654dac49eb94a6ff8a38276a0eb8de65e9a10779f9e9",
    "gki_kalamadispconf.h": "95db2b664fa09ff8c4f21c71c56b917bd2eac930ff6f4bf2c8e0f409dad1d548",
    "msm_kms.h": "17d538afbf222bc7f6bbd73ef3b9936634e0a223c3b79e0166276403f61d27f6",
}


def source(path):
    raw = path.read_bytes()
    if hashlib.sha256(raw).hexdigest() != FILES[path.name]:
        raise ValueError(f"wrong .831 input {path}")
    return raw.decode()


def ordered(code, *terms):
    start = 0
    for item in terms:
        start = code.index(item, start) + len(item)


def run(vendor, kms):
    disp = vendor / "opensource/display-drivers"
    msm = disp / "msm"
    drv = source(msm / "msm_drv.c")
    c = source(msm / "sde_power_handle.c")
    h = source(msm / "sde_power_handle.h")
    config = source(disp / "config/gki_kalamadispconf.h")
    dt = source(vendor / "proprietary/display-devicetree/display/kalama-sde.dtsi")
    rsc = source(msm / "sde_rsc.c")
    hw = source(msm / "sde_rsc_hw_v3.c")
    assert "CONFIG_DRM_MSM_MDP5" not in config and "#define CONFIG_DRM_SDE_RSC 1" in config
    ordered(source(kms), "#if IS_ENABLED(CONFIG_DRM_MSM_MDP5)", "#else",
            "static inline int msm_mdss_init", "return 0;", "#endif")
    ordered(fn(drv, "msm_runtime_resume"), "if (priv->mdss)", "msm_mdss_enable", "else",
            "sde_power_resource_enable(&priv->phandle, true)")
    ordered(fn(rsc, "sde_rsc_client_state_update"), "sde_rsc_resource_enable(rsc)",
            "case SDE_RSC_CLK_STATE:", "sde_rsc_switch_to_clk(", "sde_rsc_resource_disable(rsc)")
    ordered(fn(rsc, "sde_rsc_switch_to_clk"), "hw_ops.state_update(", "rpmh_mode_solver_set(")
    ordered(fn(hw, "sde_rsc_state_update_v3"), "if (rsc->power_collapse)",
            "sde_rsc_mode2_exit(", "case SDE_RSC_IDLE_STATE:", "sde_rsc_mode2_entry_v3(")
    ordered(fn(hw, "sde_rsc_mode2_entry_v3"), "regulator_set_mode(", "sde_rsc_mode2_entry_trigger(",
            "regulator_disable(")
    assert 'qcom,sde-rsc-version = <5>' in dt and "MASTER_MDP_DISP" in dt
    mdp = dt.split("&mdss_mdp {")[1].split("qcom,platform-supply-entries")[0]
    assert "MASTER_MDP " in mdp and "MASTER_LLCC " in mdp
    buses = re.findall(r'"([^"]+)"', mdp.split("interconnect-names =")[1].split(";")[0])
    assert buses == ["qcom,sde-data-bus0", "qcom,sde-ebi-bus", "qcom,sde-reg-bus"]
    quotas = [int(s) for s in re.search(r"qcom,sde-ib-bw-vote = <([^>]+)>", mdp)[1].split()]
    assert quotas == [2500000, 0, 800000] and "ib_quota[i]*1000" in fn(c, "sde_power_bus_parse")
    assert '"qcom,sde-llcc-bus"' in c and 'SDE_POWER_HANDLE_DBUS_ID_LLCC' in h
    defs = re.findall(r"^#define (?:SDE_POWER_HANDLE_\w+_QUOTA|SDE_POWER_EVENT_\w+|DATA_BUS_PATH_MAX)\s+\S+", h, re.M)
    defs += [re.search(r"enum " + tag + r" \{[^}]+\};", h)[0] for tag in
             ("SDE_POWER_HANDLE_DBUS_ID", "mdss_bus_vote_type")]
    body = "\n".join(fn(c, name) for name in ("_sde_power_data_bus_set_quota",
                      "sde_power_rsc_update", "sde_power_resource_enable"))
    test = (HERE / "test-phb110-stock-power.c").read_text()
    test = test.replace("/* DEFINITIONS */", "\n".join(defs)).replace("/* FUNCTIONS */", body)
    test = test.replace("/* QUOTAS */", ",".join(str(n * 1000) + "ULL" for n in quotas))
    with tempfile.TemporaryDirectory() as folder:
        exe = Path(folder) / "stock"
        sp.run(["aarch64-linux-gnu-gcc", "-O2", "-static", "-std=gnu11", "-Werror", "-x", "c", "-",
                "-o", exe], input=test, text=True, check=True)
        sp.run(["qemu-aarch64-static", exe], check=True)


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("Assertions required")
    run(*map(Path, sys.argv[1:]))
