#!/usr/bin/env python3
"""Compare the F1.1 USB repeater with the isolated init cleanup using ARM64 mocks."""
from pathlib import Path
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
PATCH = HERE.parents[1] / "patches/salami-usb-repeater-init-unwind.patch"

STUBS = r"""
#include <stdbool.h>
typedef unsigned int u32;
typedef int s32;
typedef unsigned char u8;
enum phy_mode { PHY_MODE_INVALID, PHY_MODE_USB_HOST, PHY_MODE_USB_DEVICE };
struct device { struct device_node *of_node; };
struct phy { struct eusb2_repeater *priv; };
#define phy_get_drvdata(p) ((p)->priv)
#define BIT(x) (1u << (x))
#define dev_err(...)
#define of_property_read_u8(node,name,val) ((void)(node),-ENOENT)
#define of_property_read_s32(node,name,val) ((void)(node),-ENOENT)
static int poll_status, enable_error, disable_error, balance, releases;
#define regmap_read_poll_timeout(m,reg,x,...) ((void)sizeof(x),poll_status)
static int regulator_bulk_enable(int n, void *p) {
    assert(n == 2);
    if (enable_error) return -EIO;
    ++balance;
    return 0;
}
static int regulator_bulk_disable(int n, void *p) {
    assert(n == 2 && balance > 0);
    ++releases;
    if (disable_error) return -EIO;
    --balance;
    return 0;
}
static int regmap_write(struct regmap *m, unsigned reg, unsigned val) {
    assert((reg >> 8) == 0xfd);
    m->reg[reg & 255] = val;
    return 0;
}
"""

CASES = r"""
int main(void) {
    struct device d = {0};
    struct regmap m = {0};
    struct eusb2_repeater r = {.dev=&d, .regmap=&m, .base=0xfd00,
                               .cfg=&pm8550b_eusb2_cfg, .mode=PHY_MODE_USB_DEVICE, .salami=true};
    struct phy p = {.priv=&r};
    enable_error = 1;
    assert(eusb2_repeater_init(&p) == -EIO && !balance && !releases);
    enable_error = 0;
    poll_status = -ETIMEDOUT;
    for (int i = 0; i < 8; ++i) {
        assert(eusb2_repeater_init(&p) == -ETIMEDOUT);
        assert(balance == (FIXED ? 0 : i+1));
    }
    poll_status = 0;
    assert(!eusb2_repeater_init(&p));
    assert(!eusb2_repeater_exit(&p));
    printf("%s after eight timeouts, retry and exit: %d outstanding enables\n",
           FIXED ? "CANDIDATE" : "CONTROL", balance);
    if (!FIXED) return balance != 8;
    assert(!balance && releases == 9);
    m.fail_read = m.reads + 1;
    assert(eusb2_repeater_init(&p) == -EIO && !balance && releases == 10);
    r.salami = false;
    poll_status = -EIO;
    assert(eusb2_repeater_init(&p) == -EIO && !balance && releases == 11);
    disable_error = 1;
    poll_status = -ETIMEDOUT;
    assert(eusb2_repeater_init(&p) == -ETIMEDOUT && releases == 12 && balance == 1);
    puts("PASS enable, poll, tuning, retry, exit and cleanup error propagation");
}
"""


def test(source, tmp, fixed):
    fixture = (HERE / "test-phb110-usb-tune.c").read_text().split('#include "phb110-usb-tune.h"')[0]
    def section(start, end):
        return source[source.index(start):source.index(end, source.index(start))]
    code = (fixture + STUBS +
            section("/* eUSB2 status registers", "static const struct eusb2_repeater_init_tbl_reg smb2360") +
            section("static const struct eusb2_repeater_cfg pm8550b", "static const struct eusb2_repeater_cfg pmiv0104") +
            section("static int salami_set_tuning(", "static int eusb2_repeater_set_mode(") +
            section("static int eusb2_repeater_exit(", "static const struct phy_ops") + CASES)
    exe = tmp / "check"
    subprocess.run(["aarch64-linux-gnu-gcc", "-Wall", "-Werror", "-O2", "-static", "-x", "c",
                    f"-DFIXED={fixed}", "-", "-o", exe], input=code, text=True, check=True)
    subprocess.run(["qemu-aarch64-static", exe], check=True)


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("Usage: test-phb110-repeater-init.py F11_NCM_OUTPUT")
    driver = Path(sys.argv[1]).resolve() / "image-kernel-upper/drivers/phy/qualcomm/phy-qcom-eusb2-repeater.c"
    with tempfile.TemporaryDirectory() as work:
        tmp = Path(work)
        updated = subprocess.check_output(["patch", "--batch", "--forward", "--silent", "-F0", "-o", "-", driver],
                                          cwd=tmp, input=PATCH.read_bytes())
        test(driver.read_text(), tmp, 0)
        test(updated.decode(), tmp, 1)
