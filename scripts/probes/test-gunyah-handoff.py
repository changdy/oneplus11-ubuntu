#!/usr/bin/env python3
"""Check visibility of synthetic Gunyah nodes across Salami's real FDT handoff."""
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile

fixture = runpy.run_path(str(Path(__file__).with_name("test-phb110-fdt-pair.py")))
main = r"""
int main(int argc, char **argv)
{
    assert(argc == 3);
    size_t bytes = load(argv[1], board);
    assert(fdt_path_offset(board, "/hypervisor") == -FDT_ERR_NOTFOUND);
    assert(!fdt_create_empty_tree(stock, sizeof(stock)));
    assert(!fdt_setprop_string(stock, 0, "compatible", "qcom,kalama-mtp"));
    assert(!fdt_setprop_string(stock, 0, "model", "Qualcomm Technologies, Inc. Kalama MTP,salami"));
    assert(!fdt_setprop_u32(stock, 0, "#address-cells", 2));
    assert(!fdt_setprop_u32(stock, 0, "#size-cells", 2));
    int chosen = fdt_add_subnode(stock, 0, "chosen");
    assert(!fdt_setprop_string(stock, chosen, "bootargs", "oplusboot.prjname=22811"));
    int mem = fdt_add_subnode(stock, 0, "memory@80000000");
    fdt32_t reg[] = {0, cpu_to_fdt32(0x80000000), cpu_to_fdt32(2), 0};
    assert(!fdt_setprop_string(stock, mem, "device_type", "memory"));
    assert(!fdt_setprop(stock, mem, "reg", reg, sizeof(reg)));
    assert(fdt_add_subnode(stock, 0, "reserved-memory") >= 0);
    const char *rm = "qcom,resource-manager-1-0";
    if (strcmp(argv[2], "absent")) {
        int soc = fdt_add_subnode(stock, 0, "soc");
        int gic = fdt_add_subnode(stock, soc, "interrupt-controller@17a00000");
        assert(!fdt_setprop_u32(stock, gic, "phandle", 1));
        int hyp = fdt_add_subnode(stock, 0, "hypervisor");
        assert(!fdt_setprop_string(stock, hyp, "compatible", argv[2]));
        assert(!fdt_setprop_u32(stock, hyp, "interrupt-parent", 1));
        int node = fdt_add_subnode(stock, hyp, "resource-manager");
        assert(!fdt_setprop_string(stock, node, "compatible", rm));
        assert(!fdt_setprop_u32(stock, node, "qcom,free-irq-start", 100));
        assert(!fdt_setprop_u32(stock, node, "reg", 0x1234));
        assert(fdt_node_offset_by_compatible(stock, -1, rm) >= 0);
    }
    assert(!fdt_pack(stock));
    int ret = fdt_handoff_prepare(stock, (char *)board, (char *)board + bytes,
                                  out, &work, 0xa0000000, 0xa8000000);
    if (ret) { fprintf(stderr, "handoff %s\n", fdt_strerror(ret)); return 1; }
    assert(fdt_getprop(out, fdt_path_offset(out, "/chosen"), "linux,fdt-handoff", NULL));
    assert(fdt_path_offset(out, "/hypervisor") == -FDT_ERR_NOTFOUND);
    assert(fdt_node_offset_by_compatible(out, -1, rm) == -FDT_ERR_NOTFOUND);
    int length;
    const fdt32_t *flags = fdt_getprop(out, fdt_path_offset(out, "/chosen"),
                                      "oneplus,stock-gh-presence", &length);
    int dump_len = 0, irq_len = 0;
    const void *dump = fdt_getprop(out, fdt_path_offset(out, "/chosen"),
                                   "oneplus,stock-gh-fdt", &dump_len);
    const char *irq_parent = fdt_getprop(out, fdt_path_offset(out, "/chosen"),
                                         "oneplus,stock-gh-irq-parent", &irq_len);
#ifdef DIAGNOSTIC
    unsigned int expected = !strcmp(argv[2], "absent") ? 0 :
                            !strcmp(argv[2], "qcom,gunyah-hypervisor") ? 5 : 6;
    assert(flags && length == 4 && fdt32_to_cpu(*flags) == expected);
    if (strcmp(argv[2], "absent")) {
        /* Note: fdt_getprop returns a pointer into out's prop data, which may be unaligned; copy out or check with fdt_check_header after memcpy. */
        static unsigned char dump_copy[32768];
        assert(dump && dump_len > 0 && (size_t)dump_len <= sizeof(dump_copy));
        memcpy(dump_copy, dump, dump_len);
        assert(!fdt_check_header(dump_copy));
        int dhyp = fdt_path_offset(dump_copy, "/hypervisor");
        assert(dhyp >= 0 && !fdt_node_check_compatible(dump_copy, dhyp, argv[2]));
        int drm = fdt_path_offset(dump_copy, "/hypervisor/resource-manager");
        assert(drm >= 0 && !fdt_node_check_compatible(dump_copy, drm, rm));
        int firq_len = 0;
        const fdt32_t *firq = fdt_getprop(dump_copy, drm, "qcom,free-irq-start", &firq_len);
        assert(firq && firq_len == 4 && fdt32_to_cpu(*firq) == 100);
        assert(irq_parent && irq_len > 0 && strstr(irq_parent, "interrupt-controller@17a00000"));
    } else {
        assert(!dump && dump_len == -FDT_ERR_NOTFOUND);
        assert(!irq_parent && irq_len == -FDT_ERR_NOTFOUND);
    }
    printf("presence=%u ", expected);
#else
    assert(!flags && length == -FDT_ERR_NOTFOUND);
    assert(!dump && dump_len == -FDT_ERR_NOTFOUND);
    assert(!irq_parent && irq_len == -FDT_ERR_NOTFOUND);
#endif
    printf("PASS input=%s output=no-hypervisor,no-rm\n", argv[2]);
}
"""

if __name__ == "__main__":
    if len(sys.argv) not in (3, 4):
        sys.exit("Usage: test-gunyah-handoff.py KERNEL_SOURCE SALAMI_DTB [DIAGNOSTIC_PATCH]")
    src = Path(sys.argv[1]).resolve()
    lib = src / "scripts/dtc/libfdt"
    code = (src / "arch/arm64/kernel/fdt-handoff.c").read_text()
    options = []
    if len(sys.argv) == 4:
        code = subprocess.run(["patch", "--batch", "--fuzz=0", "-o", "-",
                               src / "arch/arm64/kernel/fdt-handoff.c", Path(sys.argv[3]).resolve()],
                              cwd="/tmp", capture_output=True, text=True, check=True).stdout
        options = ["-DDIAGNOSTIC"]
    code = code[code.index("#define FDT_HANDOFF_CAPACITY"):code.index("/* The tree to boot must outlive init")]
    with tempfile.TemporaryDirectory() as folder:
        c = Path(folder) / "test.c"
        binary = c.with_suffix("")
        c.write_text(fixture["HEADER"] + code + fixture["BODY"].split("int main(")[0] + main)
        for cc, runner in (("gcc", []), ("aarch64-linux-gnu-gcc", ["qemu-aarch64-static"])):
            print(cc, flush=True)
            subprocess.run([cc, *options, "-static", "-O2", "-I", lib, c, *sorted(lib.glob("*.c")), "-o", binary], check=True)
            for mode in ("absent", "qcom,gunyah-hypervisor", "qcom,haven-hypervisor"):
                subprocess.run([*runner, binary, sys.argv[2], mode], check=True)
