#!/usr/bin/env python3
"""Run the original and rebuilt gadget TX callbacks with a stalled USB IN queue."""
from hashlib import sha256
from pathlib import Path
import re
import subprocess
import sys
import tempfile


def function(src, name):
    match = re.search(r"^static [^\n;]*\b" + name + r"\([^;{]*?\n\{.*?^\}",
                      src, re.MULTILINE | re.DOTALL)
    if not match:
        raise ValueError(name)
    return match[0] + "\n"


def run(kernel, package):
    path = Path("drivers/usb/gadget/function")
    ether = (kernel / path / "u_ether.c").read_text()
    original = (kernel / path / "f_ncm.c").read_text()
    candidate = (package / "image-kernel-upper" / path / "f_ncm.c").read_text()
    if sha256(ether.encode()).hexdigest() != "6946352e44f396f7254d5b4c54d6a7d7ed1b962cb248e1acadc2a253774865bf":
        raise ValueError("unexpected gether implementation")
    with tempfile.TemporaryDirectory() as tmp:
        for fixed, ncm in enumerate((original, candidate)):
            src = "".join(re.search(r"^#define " + name + r"\s+\d+", ncm, re.M)[0] + "\n"
                          for name in ("TX_TIMEOUT_NSECS", "TX_MAX_NUM_DPE", "NTB_DEFAULT_IN_SIZE"))
            src += ncm[ncm.index("struct ndp_parser_opts {"):ncm.index("static const struct ndp_parser_opts ndp32_opts")]
            if fixed:
                for name in ("ncm_set_alt", "ncm_disable"):
                    if "ncm_disconnect(ncm);" not in function(ncm, name):
                        raise ValueError(name)
                src += function(ncm, "ncm_drop_tx") + function(ncm, "ncm_disconnect")
            src += "".join(function(ncm, name) for name in
                           ("put_ncm", "package_for_tx", "ncm_wrap_ntb", "ncm_tx_timeout"))
            src += "".join(function(ether, name) for name in
                           ("tx_complete", "is_promisc", "eth_start_xmit"))
            (Path(tmp) / "tx.h").write_text(src)
            exe = Path(tmp) / "test"
            subprocess.run(["aarch64-linux-gnu-gcc", "-O2", "-static", "-Wall", "-Werror",
                            f"-DFIXED={fixed}", "-I", tmp, Path(__file__).with_suffix(".c"),
                            "-o", exe], check=True)
            subprocess.run(["qemu-aarch64-static", exe], check=True)


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("usage: test-phb110-ncm.py BASE/work/kernel F11_NCM_OUTPUT")
    run(*map(Path, sys.argv[1:]))
