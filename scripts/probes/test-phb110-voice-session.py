#!/usr/bin/env python3
"""Compile the candidate VCPM functions with a fake synchronous DSP transport."""
from pathlib import Path
import re
import subprocess
import sys
import tempfile


def function(src, name):
    match = re.search(r"^(?:static )?(?:int|void) " + name + r"\([^;{]*?\n\{.*?^\}",
                      src, re.MULTILINE | re.DOTALL)
    if not match:
        raise ValueError(name)
    return match[0] + "\n"


def test(qdsp):
    core = (qdsp / "q6apm.c").read_text()
    ar = (qdsp / "audioreach.c").read_text()
    h = (qdsp / "audioreach.h").read_text()
    source = "".join(re.search(r"^#define " + name + r"\s+0x[\da-fA-F]+", h, re.M)[0] + "\n"
                     for name in ("APM_CMD_SET_CFG", "VCPM_MODULE_INSTANCE_ID", "VOICE_VSID_SUB1",
                                  "VOICE_VSID_LB_SUB1", "VOICE_VSID_LB_SUB2", "VCPM_PARAM_ID_VSID",
                                  "VCPM_PARAM_ID_TX_DEV_PP_CHANNEL_INFO",
                                  "VCPM_PARAM_ID_VOC_PKT_LOOPBACK_DELAY"))
    source += h[h.index("struct apm_module_param_data  {"):h.index("struct apm_module_param_shared_data  {")]
    source += core[core.index("static const char * const q6apm_voice_tx_texts"):
                   core.index("static SOC_ENUM_SINGLE_EXT_DECL(q6apm_voice_tx_enum")]
    source += function(core, "q6apm_voice_tx_put") + function(core, "q6apm_voice_release")
    source += function(ar, "audioreach_send_vcpm_param") + function(ar, "audioreach_send_voice_config")
    with tempfile.TemporaryDirectory() as tmp:
        (Path(tmp) / "session.h").write_text(source)
        exe = Path(tmp) / "session"
        for cc, runner in (("gcc", []), ("aarch64-linux-gnu-gcc", ["qemu-aarch64-static"])):
            subprocess.run([cc, "-std=gnu11", "-O2", "-Wall", "-Werror", "-static", "-I", tmp,
                            Path(__file__).with_suffix(".c"), "-o", exe], check=True)
            subprocess.run([*runner, exe], check=True)


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("usage: test-phb110-voice-session.py MODULES/kernel-upper/sound/soc/qcom/qdsp6")
    test(Path(sys.argv[1]))
