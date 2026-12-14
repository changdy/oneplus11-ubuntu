#!/usr/bin/env python3
"""Test callbacks from the actual --usb-trial build, with mocked hardware."""
from pathlib import Path
import re
import runpy
import subprocess
import sys
import tempfile
from unittest.mock import patch

HERE = Path(__file__).resolve().parent
DRIVERS = Path(sys.argv[1]) / "image-kernel-upper/drivers"


def function(source, name):
    match = re.search(r"^static [^\n;]*\b" + name + r"\([^;{]*?\n\{.*?^\}",
                      source, re.MULTILINE | re.DOTALL)
    if not match:
        raise ValueError(name)
    return match[0] + "\n"


def run(source):
    with tempfile.TemporaryDirectory() as tmp:
        binary = Path(tmp) / "check"
        subprocess.run(["aarch64-linux-gnu-gcc", "-static", "-O2", "-Wall", "-Werror",
                        "-I", HERE, "-x", "c", "-", "-o", binary],
                       input=source, text=True, check=True)
        subprocess.run(["qemu-aarch64-static", binary], check=True)


def udc():
    src = (DRIVERS / "usb/gadget/udc/core.c").read_text()
    functions = "".join(function(src, name) for name in (
        "usb_gadget_connect_locked", "usb_gadget_disconnect_locked",
        "usb_gadget_udc_start_locked", "usb_gadget_udc_stop_locked", "soft_connect_store"))
    run("""
#include <assert.h>
#include <errno.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
#include <sys/types.h>
#define __must_hold(x)
#define trace_usb_gadget_connect(g,r)
#define trace_usb_gadget_disconnect(g,r)
#define mutex_lock(x)
#define mutex_unlock(x)
#define dev_err(...)
#define device_lock(x)
#define device_unlock(x)
#define container_of(d,t,m) ((struct usb_udc *)(d))
#define sysfs_streq(x,y) (strcmp((x),(y))==0)
struct device { int dummy; };
struct device_attribute;
struct usb_udc;
struct usb_gadget;
struct driver { void (*disconnect)(struct usb_gadget*); };
struct ops {
    int (*pullup)(struct usb_gadget*, int);
    int (*udc_start)(struct usb_gadget*, struct driver*);
    void (*udc_stop)(struct usb_gadget*);
};
struct usb_gadget {
    struct ops *ops;
    struct usb_udc *udc;
    bool connected, deactivated;
};
struct usb_udc {
    struct device dev;
    struct driver *driver;
    struct usb_gadget *gadget;
    bool allow_connect, started;
};
""" + functions + """
static int down_ret, start_ret, up_ret, starts, stops, ups, downs;
static void noop(struct usb_gadget *g) {}
static void stop(struct usb_gadget *g) { stops++; }
static int start(struct usb_gadget *g, struct driver *d) { starts++; return start_ret; }
static int pull(struct usb_gadget *g, int on) {
    if (on) { ups++; return up_ret; }
    downs++;
    return down_ret;
}
#define request(s) soft_connect_store(&u.dev, NULL, s, sizeof(s)-1)
int main(void) {
    struct driver driver = {noop};
    struct ops ops = {pull, start, stop};
    struct usb_udc u = {.driver=&driver, .allow_connect=true, .started=true};
    struct usb_gadget g = {.ops=&ops, .udc=&u, .connected=true};
    u.gadget = &g;
    down_ret = -ETIMEDOUT;
    assert(request("disconnect") == -ETIMEDOUT && !g.connected && !u.started);
    assert(request("connect") == 7 && g.connected && u.started && ups == 1);
    assert(request("connect") == 7 && ups == 1 && starts == 1);
    down_ret = 0;
    assert(request("disconnect") == 10 && !g.connected);
    assert(request("disconnect") == 10 && stops == 2 && downs == 2);
    start_ret = -EIO;
    assert(request("connect") == -EIO && !u.started && ups == 1);
    start_ret = 0;
    up_ret = -ETIMEDOUT;
    assert(request("connect") == -ETIMEDOUT && u.started && !g.connected);
    up_ret = 0;
    assert(request("connect") == 7 && g.connected && starts == 3 && ups == 3);
    /* configfs unbind calls disconnect and stop without soft_connect_store. */
    down_ret = -ETIMEDOUT;
    u.allow_connect = false;
    assert(usb_gadget_disconnect_locked(&g) == -ETIMEDOUT);
    usb_gadget_udc_stop_locked(&u);
    assert(!g.connected && !u.started && stops == 3);
    assert(!usb_gadget_udc_start_locked(&u));
    u.allow_connect = true;
    assert(!usb_gadget_connect_locked(&g) && g.connected && ups == 4);
    assert(request("invalid") == -EINVAL);
    u.driver = NULL;
    assert(request("connect") == -EOPNOTSUPP);
    puts("PASS UDC timeout, soft connect, configfs rebind, duplicate calls and errors");
}
""")


def repeater():
    src = (DRIVERS / "phy/qualcomm/phy-qcom-eusb2-repeater.c").read_text()
    fixture = (HERE / "test-phb110-usb-tune.c").read_text()
    run(fixture)
    constants = "\n".join(re.findall(r"^#define EUSB2_TUNE_.*", src, re.MULTILINE))
    table = src[src.index("static const struct salami_usb_field"):src.index("struct eusb2_repeater {")]
    run(fixture.split('#include "phb110-usb-tune.h"')[0] + constants + """
#include <stdbool.h>
#define dev_err(...)
typedef unsigned char u8;
enum phy_mode { PHY_MODE_USB_DEVICE, PHY_MODE_USB_HOST };
struct eusb2_repeater {
    struct regmap *regmap;
    unsigned int base;
    bool salami, saved;
    u8 startup[5];
};
""" + table + function(src, "salami_set_tuning") + """
int main(void) {
    const struct regmap original = {.reg = {[0x50] = 0, 0xa8, 1, 1, 3, 3, 0, 5}};
    const unsigned int stock[] = {0, 0xac, 1, 6, 4, 2, 0, 6};
    struct regmap m = original;
    struct eusb2_repeater r = {.regmap=&m, .base=0xfd00};
    assert(!salami_set_tuning(&r, PHY_MODE_USB_DEVICE) && !m.writes);
    r.salami = true;
    assert(!salami_set_tuning(&r, PHY_MODE_USB_HOST) && !m.writes);
    for (int i = 0; i < 3; ++i) {
        assert(!salami_set_tuning(&r, PHY_MODE_USB_DEVICE));
        assert(!salami_set_tuning(&r, PHY_MODE_USB_DEVICE));
        assert(!memcmp(m.reg + 0x50, stock, sizeof(stock)));
        assert(!salami_set_tuning(&r, PHY_MODE_USB_HOST));
        assert(!memcmp(m.reg, original.reg, sizeof(m.reg)));
    }
    for (int i = 1; i <= 15; ++i) {
        m = original;
        r.saved = false;
        if (i <= 10) m.fail_read = i;
        else m.fail_write = i - 10;
        assert(salami_set_tuning(&r, PHY_MODE_USB_DEVICE) == -EIO);
        assert(!memcmp(m.reg, original.reg, sizeof(m.reg)));
    }
    puts("PASS PM8550B device, OTG restoration, unrelated board, 15 bus faults");
}
""")


def recovery():
    import hashlib

    script = runpy.run_path(str(HERE.parent / "recover-phb110-usb.py"))
    recover = script["recover"]
    controller = script["CONTROLLER"]
    recover.__globals__["NOTES"] = hashlib.sha256(b"test").hexdigest()
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        gadget = root / script["GADGET"]
        udc = root / "class/udc" / controller
        carrier = root / "class/net/usb0/carrier"
        role = root / "class/usb_role/a600000.usb-role-switch/role"
        initial = {
            root / "kernel/notes": "test",
            root / "firmware/devicetree/base/compatible": "oneplus,salami",
            root / "class/power_supply/qcom-battmgr-usb/online": "1",
            role: "device", carrier: "0",
            gadget / "UDC": controller, gadget / "max_speed": "super-speed-plus",
            gadget / "idVendor": "0x1d6b", gadget / "idProduct": "0x0104",
            gadget / "functions/ncm.usb0/ifname": "usb0",
            udc / "state": "default", udc / "current_speed": "high-speed",
        }
        for path, value in initial.items():
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(value)
        config = gadget / "configs/c.1"
        config.mkdir(parents=True)
        (config / "ncm.usb0").symlink_to(gadget / "functions/ncm.usb0")

        def fail(expected):
            try:
                recover(root, True)
            except RuntimeError as exc:
                assert expected in str(exc)
            else:
                raise AssertionError("unexpected change")

        def enumerate_usb(_):
            if (gadget / "max_speed").read_text().strip() == "full-speed":
                (udc / "state").write_text("configured")
                (udc / "current_speed").write_text("full-speed")
                carrier.write_text("1")

        with patch("time.sleep"):
            role.write_text("host")
            fail("Unexpected board")
            role.write_text("device")
            recover(root)
            assert (gadget / "UDC").read_text() == controller
            fail("did not acquire carrier")
            assert (gadget / "UDC").read_text().strip() == controller
            assert (gadget / "max_speed").read_text().strip() == "super-speed-plus"
        with patch("time.sleep", side_effect=enumerate_usb):
            recover(root, True)
            assert carrier.read_text() == "1"
        with patch.object(Path, "write_text", side_effect=AssertionError("already up")):
            recover(root, True)
        print("PASS fallback refused host mode, restored failed trial, left live NCM alone")


if __name__ == "__main__":
    udc()
    repeater()
    recovery()
