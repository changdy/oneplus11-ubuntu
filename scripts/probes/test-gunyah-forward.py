#!/usr/bin/env python3
"""Verify dynamic /hypervisor forwarding and 3->4-cell GICv3 IRQ expansion."""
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

    if (!strcmp(argv[2], "present")) {
        int soc = fdt_add_subnode(stock, 0, "soc");
        int gic = fdt_add_subnode(stock, soc, "interrupt-controller@17100000");
        assert(!fdt_setprop_string(stock, gic, "compatible", "arm,gic-v3"));
        assert(!fdt_setprop_u32(stock, gic, "#interrupt-cells", 3));
        assert(!fdt_setprop_u32(stock, gic, "phandle", 1));

        int hyp = fdt_add_subnode(stock, 0, "hypervisor");
        static const char hyp_compat[] = "qcom,gunyah-hypervisor-1.0\0qcom,gunyah-hypervisor\0simple-bus";
        assert(!fdt_setprop(stock, hyp, "compatible", hyp_compat, sizeof(hyp_compat)));
        assert(!fdt_setprop_u32(stock, hyp, "#address-cells", 2));
        assert(!fdt_setprop_u32(stock, hyp, "#size-cells", 0));
        assert(!fdt_setprop_u32(stock, hyp, "interrupt-parent", 1));
        assert(!fdt_setprop_u32(stock, hyp, "phandle", 42));

        int rm = fdt_add_subnode(stock, hyp, "qcom,resource-manager-rpc@7eee809d791206b2");
        static const char rm_compat[] =
            "qcom,resource-manager-1-0\0qcom,resource-manager\0qcom,gunyah-message-queue\0qcom,gunyah-capability";
        assert(!fdt_setprop(stock, rm, "compatible", rm_compat, sizeof(rm_compat)));
        fdt32_t rm_reg[] = {
            cpu_to_fdt32(0x7eee809d), cpu_to_fdt32(0x791206b2),
            cpu_to_fdt32(0x7eee809d), cpu_to_fdt32(0x79122828),
        };
        assert(!fdt_setprop(stock, rm, "reg", rm_reg, sizeof(rm_reg)));
        fdt32_t rm_irq[] = {
            cpu_to_fdt32(0), cpu_to_fdt32(0x3a0), cpu_to_fdt32(1),
            cpu_to_fdt32(0), cpu_to_fdt32(0x3a1), cpu_to_fdt32(1),
        };
        assert(!fdt_setprop(stock, rm, "interrupts", rm_irq, sizeof(rm_irq)));
        assert(!fdt_setprop_u32(stock, rm, "qcom,free-irq-start", 0x3c0));
        assert(!fdt_setprop_u32(stock, rm, "qcom,rx-queue-depth", 8));
        assert(!fdt_setprop_u32(stock, rm, "qcom,tx-queue-depth", 8));
        assert(!fdt_setprop_u32(stock, rm, "qcom,rx-message-size", 0xf0));
        assert(!fdt_setprop_u32(stock, rm, "qcom,tx-message-size", 0xf0));
        assert(!fdt_setprop(stock, rm, "qcom,is-full-duplex", "", 0));

        int wdt = fdt_add_subnode(stock, hyp, "qcom,gh-watchdog");
        assert(!fdt_setprop_string(stock, wdt, "compatible", "qcom,gh-watchdog"));
        fdt32_t wdt_irq[] = { cpu_to_fdt32(0), cpu_to_fdt32(0), cpu_to_fdt32(1) };
        assert(!fdt_setprop(stock, wdt, "interrupts", wdt_irq, sizeof(wdt_irq)));

        int vm = fdt_add_subnode(stock, hyp, "qcom,gunyah-vm");
        static const char vm_compat[] = "qcom,gunyah-vm-id-1.0\0qcom,gunyah-vm-id";
        assert(!fdt_setprop(stock, vm, "compatible", vm_compat, sizeof(vm_compat)));
        assert(!fdt_setprop_u32(stock, vm, "qcom,vmid", 3));
        assert(!fdt_setprop_string(stock, vm, "qcom,vendor", "Qualcomm"));
    }

    assert(!fdt_pack(stock));
    int ret = fdt_handoff_prepare(stock, (char *)board, (char *)board + bytes,
                                  out, &work, 0xa0000000, 0xa8000000);
    if (ret) { fprintf(stderr, "handoff %s\n", fdt_strerror(ret)); return 1; }
    assert(fdt_getprop(out, fdt_path_offset(out, "/chosen"), "linux,fdt-handoff", NULL));

    int hyp_out = fdt_path_offset(out, "/hypervisor");
    if (!strcmp(argv[2], "absent")) {
        assert(hyp_out == -FDT_ERR_NOTFOUND);
        printf("PASS input=absent output=no-hypervisor\n");
        return 0;
    }

    assert(hyp_out >= 0);
    assert(!fdt_node_check_compatible(out, hyp_out, "qcom,gunyah-hypervisor-1.0"));
    assert(!fdt_getprop(out, hyp_out, "phandle", NULL));
    assert(!fdt_getprop(out, hyp_out, "interrupt-parent", NULL));

    int rm_out = fdt_path_offset(out, "/hypervisor/qcom,resource-manager-rpc@7eee809d791206b2");
    assert(rm_out >= 0 && !fdt_node_check_compatible(out, rm_out, "qcom,resource-manager-1-0"));
    int len = 0;
    const fdt32_t *regp = fdt_getprop(out, rm_out, "reg", &len);
    assert(regp && len == 16);
    assert(fdt32_to_cpu(regp[0]) == 0x7eee809d && fdt32_to_cpu(regp[1]) == 0x791206b2);
    assert(fdt32_to_cpu(regp[2]) == 0x7eee809d && fdt32_to_cpu(regp[3]) == 0x79122828);
    const fdt32_t *firq = fdt_getprop(out, rm_out, "qcom,free-irq-start", &len);
    assert(firq && len == 4 && fdt32_to_cpu(*firq) == 0x3c0);
    const fdt32_t *irqp = fdt_getprop(out, rm_out, "interrupts", &len);
    assert(irqp && len == 32);
    assert(fdt32_to_cpu(irqp[0]) == 0 && fdt32_to_cpu(irqp[1]) == 0x3a0 &&
           fdt32_to_cpu(irqp[2]) == 1 && fdt32_to_cpu(irqp[3]) == 0);
    assert(fdt32_to_cpu(irqp[4]) == 0 && fdt32_to_cpu(irqp[5]) == 0x3a1 &&
           fdt32_to_cpu(irqp[6]) == 1 && fdt32_to_cpu(irqp[7]) == 0);

    int wdt_out = fdt_path_offset(out, "/hypervisor/qcom,gh-watchdog");
    assert(wdt_out >= 0 && !fdt_node_check_compatible(out, wdt_out, "qcom,gh-watchdog"));
    const fdt32_t *wirq = fdt_getprop(out, wdt_out, "interrupts", &len);
    assert(wirq && len == 16);
    assert(fdt32_to_cpu(wirq[0]) == 0 && fdt32_to_cpu(wirq[1]) == 0 &&
           fdt32_to_cpu(wirq[2]) == 1 && fdt32_to_cpu(wirq[3]) == 0);

    int vm_out = fdt_path_offset(out, "/hypervisor/qcom,gunyah-vm");
    assert(vm_out >= 0 && !fdt_node_check_compatible(out, vm_out, "qcom,gunyah-vm-id-1.0"));
    const fdt32_t *vmid = fdt_getprop(out, vm_out, "qcom,vmid", &len);
    assert(vmid && len == 4 && fdt32_to_cpu(*vmid) == 3);
    printf("PASS input=present output=forwarded-hypervisor,irq-3to4\n");
    return 0;
}
"""

if __name__ == "__main__":
    if len(sys.argv) != 4:
        sys.exit("Usage: test-gunyah-forward.py KERNEL_SOURCE SALAMI_DTB FORWARD_PATCH")
    src = Path(sys.argv[1]).resolve()
    lib = src / "scripts/dtc/libfdt"
    code = subprocess.run(["patch", "--batch", "--fuzz=0", "-o", "-",
                           src / "arch/arm64/kernel/fdt-handoff.c", Path(sys.argv[3]).resolve()],
                          cwd="/tmp", capture_output=True, text=True, check=True).stdout
    code = code[code.index("#define FDT_HANDOFF_CAPACITY"):code.index("/* The tree to boot must outlive init")]
    with tempfile.TemporaryDirectory() as folder:
        c = Path(folder) / "test.c"
        binary = c.with_suffix("")
        c.write_text(fixture["HEADER"] + code + fixture["BODY"].split("int main(")[0] + main)
        for cc, runner in (("gcc", []), ("aarch64-linux-gnu-gcc", ["qemu-aarch64-static"])):
            print(cc, flush=True)
            subprocess.run([cc, "-static", "-O2", "-I", lib, c, *sorted(lib.glob("*.c")), "-o", binary], check=True)
            for mode in ("absent", "present"):
                subprocess.run([*runner, binary, sys.argv[2], mode], check=True)
