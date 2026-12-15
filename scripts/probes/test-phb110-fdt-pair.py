#!/usr/bin/env python3
"""Exercise the actual Salami FDT handoff with a synthetic bootloader on a host CPU."""
import os
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
pair = runpy.run_path(str(HERE.parent / "peripherals/phb110-voice-pair.py"))
DTS = """/dts-v1/;
/ {
    compatible = "qcom,kalama-mtp";
    model = "Qualcomm Technologies, Inc. Kalama MTP,salami";
    #address-cells = <2>;
    #size-cells = <2>;
    chosen { bootargs = "oplusboot.prjname=22811"; };
    memory@80000000 { device_type = "memory"; reg = <0 0x80000000 2 0>; };
    reserved-memory {
        #address-cells = <2>;
        #size-cells = <2>;
        ranges;
        example@90000000 { reg = <0 0x90000000 0 0x1000>; no-map; };
    };
};
"""
HEADER = r"""
#include <stdbool.h>
#include <stdio.h>
#include <assert.h>
#include <libfdt.h>
typedef uint64_t u64;
typedef uint8_t u8;
#define __init
#define __initconst
#define ARRAY_SIZE(x) (sizeof(x)/sizeof((x)[0]))
"""
BODY = r"""
static unsigned char stock[FDT_HANDOFF_CAPACITY], board[FDT_HANDOFF_CAPACITY], out[FDT_HANDOFF_CAPACITY];
static struct fdt_handoff_work work;
static size_t load(const char *file, unsigned char *dest)
{
    FILE *f = fopen(file, "rb");
    assert(f);
    size_t len = fread(dest, 1, FDT_HANDOFF_CAPACITY, f);
    assert(feof(f) && len > 0);
    fclose(f);
    return len;
}
int main(int argc, char **argv)
{
    int len = 0;
    assert(argc == 4);
    load(argv[1], stock);
    size_t bytes = load(argv[2], board);
    int ret = fdt_handoff_prepare(stock, (char *)board, (char *)board + bytes, out,
                                  &work, 0xa0000000, 0xa8000000);
    if (ret) { fprintf(stderr, "handoff %s\n", fdt_strerror(ret)); return 1; }
    const char *prop = fdt_getprop(out, 0, "oneplus,salami-voice-pair", &len);
    if (!strcmp(argv[3], "absent"))
        assert(!prop && len == -FDT_ERR_NOTFOUND);
    else
        assert(prop && len == 130 && !memcmp(prop, argv[3], 130));
    return 0;
}
"""


def run(*cmd, **kwargs):
    subprocess.run(cmd, check=True, **kwargs)


def exercise(base, old, new):
    source = base / "work/kernel"
    lib = source / "scripts/dtc/libfdt"
    code = (source / "arch/arm64/kernel/fdt-handoff.c").read_text()
    code = code[code.index("#define FDT_HANDOFF_CAPACITY"):code.index("/* The tree to boot must outlive init")]
    with tempfile.TemporaryDirectory() as name:
        tmp = Path(name)
        (tmp / "test.c").write_text(HEADER + code + BODY)
        vendor = tmp / "vendor.dtb"
        run(base / "work/kernel-build/scripts/dtc/dtc", "-q", "-I", "dts", "-O", "dtb",
            "-o", vendor, input=DTS.encode())
        cases = []
        for label, folder in (("control", old), ("candidate", new)):
            image = (folder / "guard-trial/Image").read_bytes()
            appended = (folder / "salami.dtb").read_bytes()
            assert image.endswith(appended)
            raw = image[:-len(appended)]
            symbols = folder / "kernel-build-upper/System.map"
            tree = appended if label == "candidate" else (base / "work/kernel-build/arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dtb").read_bytes()
            lo, hi = pair["builtin"](raw, symbols, tree)
            dtb = tmp / (label + ".dtb")
            dtb.write_bytes(raw[lo:hi])
            binding = (folder / "combined/pair").read_text().strip()
            assert binding.encode() in appended
            cases.append((dtb, "absent" if label == "control" else binding))
        for cc, runner in (("gcc", []), ("aarch64-linux-gnu-gcc", ["qemu-aarch64-static"])):
            run(cc, "-static", "-O2", "-I", lib, tmp / "test.c", *sorted(lib.glob("*.c")), "-o", tmp / "test")
            for tree, mode in cases:
                run(*runner, tmp / "test", vendor, tree, mode)
                print("PASS", cc, tree.stem, "missing property reproduced" if mode == "absent" else "pair retained after DT handoff")


if __name__ == "__main__":
    if not __debug__ or len(sys.argv) != 4:
        sys.exit("Usage: test-phb110-fdt-pair.py BASE APPENDED_ONLY COMBINED")
    os.umask(0o077)
    exercise(*(Path(p).resolve() for p in sys.argv[1:]))
