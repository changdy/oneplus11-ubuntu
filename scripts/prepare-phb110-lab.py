#!/usr/bin/env python3
"""Assemble only the calibrated PHB110 lab pairs. Production uses its own fixed digests."""
from pathlib import Path
import argparse
import runpy

HERE = Path(__file__).resolve().parent
TRACE = (
    "c27a2b97c44ae1a0b6a35171af10ed35c7672602a7fe900b86691ada48b474bd",
    "30ebc37f628492e8e40440d79e01514071c8f2ff0414ef416ca99c9556b5c67f",
)
CHECKED = (
    "8cf8aa55027ceb14e4f38716ab0591dc7d456b02281b64dce167a1a6807c5be1",
    "0ad43de52c9beee0e71388536d6094e43549f85571edd418a74d2b055969b1c5",
)
COMMIT = (
    "7176157b4be3fc3d2f8d033c3e9ec3736baffa3ab207ea5e88354bebeca5908b",
    "34f8f47a77998e68eced45cd2576a9e7e1208b9e1f947a3bebcd0dc9e5e391de",
)
REG_FIRST = (
    "136fd210f41ed164b05b8fc309832bebc10b8d975ee8ef93251288d57b69ce7f",
    "d109a11820f43b13f6f3ab25d4ef37fa79d2bd025447f722fd8a77af6ede57bd",
)
PAIRS = {"A": TRACE, "B": CHECKED, "C": CHECKED, "D": COMMIT, "E": COMMIT, "F": COMMIT,
         "G": REG_FIRST, "H": REG_FIRST, "I": REG_FIRST, "J": REG_FIRST, "K": REG_FIRST, "L": REG_FIRST, "M": REG_FIRST, "N": REG_FIRST, "O": REG_FIRST, "P": REG_FIRST}


def assemble(lab, package, modules, config, base):
    boot = runpy.run_path(str(HERE / "prepare-salami-mm-boot.py"))
    archive = runpy.run_path(str(HERE / "phb110-initramfs.py"))
    driver, digest = PAIRS[lab]
    script = boot["render_pair"](package, modules, config, driver)
    data = archive["compose"](base.read_bytes(), modules, script)
    return script, archive["checked"](data, digest)


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("lab", choices=PAIRS)
    for arg in ["package", "out", "config", "stock"]:
        ap.add_argument(arg, type=Path)
    args = ap.parse_args()
    handoff, cpio = assemble(args.lab, args.package, args.out / "modules", args.config, args.stock)
    for name, data in [("handoff", handoff), ("fixed.cpio", cpio)]:
        with (args.out / name).open("xb") as dest:
            dest.write(data)
    print("Verified PHB110 lab", args.lab, "CPIO", PAIRS[args.lab][1])
