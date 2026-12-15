#!/usr/bin/env python3
"""Exercise the Salami eUSB2 role path on ARM64 with register and controller mocks."""
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
function = runpy.run_path(str(HERE / 'test-phb110-ncm.py'))['function']
stubs = runpy.run_path(str(HERE / 'test-phb110-repeater-init.py'))['STUBS']
tree = Path(sys.argv[1]) / 'drivers'
phy = (tree / 'phy/qualcomm/phy-qcom-eusb2-repeater.c').read_text()
snps = (tree / 'phy/phy-snps-eusb2.c').read_text()
dwc = (tree / 'usb/dwc3/core.c').read_text()
fixture = (HERE / 'test-phb110-usb-tune.c').read_text().split('#include "phb110-usb-tune.h"')[0]
fixture = fixture.replace('assert(reg == 0xfd51', 'assert(reg == 0xfde8 || reg == 0xfded || reg == 0xfd51')
fixture = fixture.replace('return ++m->writes == m->fail_write', 'return ++m->writes == m->fail_write || m->writes == second_error')
fixture = 'static unsigned int second_error;\n' + fixture
code = fixture + stubs.replace('struct eusb2_repeater *priv;', 'void *priv;')
code += phy[phy.index('/* eUSB2 status registers'):phy.index('static const struct eusb2_repeater_init_tbl_reg smb2360')]
code += phy[phy.index('static const struct eusb2_repeater_cfg pm8550b'):phy.index('static const struct eusb2_repeater_cfg pmiv0104')]
code += phy[phy.index('static int salami_set_tuning('):phy.index('static const struct phy_ops eusb2_repeater_ops')]
code += r"""
struct snps_eusb2_hsphy { struct phy *repeater; enum phy_mode mode; };
#define phy_set_mode_ext eusb2_repeater_set_mode
"""
code += function(snps, 'snps_eusb2_hsphy_set_mode')
code += r"""
#include <stdlib.h>
struct dwc3 {
    unsigned current_dr_role, desired_dr_role;
    void *xhci;
    int edev, desired_otg_role, usb2_phy, num_usb2_ports, num_usb3_ports, dis_split_quirk;
    struct phy *usb2_generic_phy[1];
};
struct work_struct { struct dwc3 *dwc; };
static int pm, buffers, host, gadget;
static bool fail_start, fail_reset, fail_pm;
#define work_to_dwc(w) (w)->dwc
#define of_machine_is_compatible(s) true
#define mutex_lock(...)
#define mutex_unlock(...)
#define spin_lock_irqsave(l,f) ((f)=0)
#define spin_unlock_irqrestore(l,f) ((void)(f))
#define pm_runtime_get_sync(d) (++pm, fail_pm ? -EIO : 1)
#define pm_runtime_put_noidle(d) (--pm)
#define pm_runtime_put_autosuspend(d) (--pm)
#define DWC3_GCTL_PRTCAP_HOST 1
#define DWC3_GCTL_PRTCAP_DEVICE 2
#define DWC3_GCTL_PRTCAP_OTG 3
#define DWC3_OTG_ROLE_IDLE 0
#define DWC3_IP_IS(...) false
#define DWC3_VER_IS_PRIOR(...) false
#define dwc3_gadget_exit(d) do { assert(gadget==1); --gadget; } while (0)
#define dwc3_host_exit(d) do { assert(host==1); --host; } while (0)
#define dwc3_gadget_init(d) (fail_start ? -EIO : (++gadget,0))
#define dwc3_host_init(d) ((d)->xhci=(d), fail_start ? -EIO : (++host,0))
#define dwc3_event_buffers_setup(d) (++buffers)
#define dwc3_event_buffers_cleanup(d) (--buffers)
#define dwc3_core_soft_reset(d) (fail_reset ? -ETIMEDOUT : 0)
#define dwc3_otg_init(...) abort()
#define dwc3_otg_exit(...) abort()
#define dwc3_otg_update(...) abort()
#define dwc3_readl(...) 0
#define dwc3_writel(...)
#define msleep(...)
#define DWC3_GCTL_CORESOFTRESET 1
#define DWC3_GUCTL3_SPLITDISABLE 1
#define dwc3_set_prtcap(d,m,x) ((d)->current_dr_role=(m))
#define otg_set_vbus(...)
#define phy_set_mode(p,m) snps_eusb2_hsphy_set_mode(dwc->usb2_generic_phy[0],m,0)
"""
code += function(dwc, '__dwc3_set_mode')
code += r"""
int main(void)
{
    struct regmap m = {.reg={[0x50]=0,8,1,1,3,3,0,5,[0xe8]=3,[0xed]=4}};
    struct eusb2_repeater r = {.regmap=&m,.base=0xfd00,.cfg=&pm8550b_eusb2_cfg,.salami=true};
    struct phy child={&r};
    struct snps_eusb2_hsphy p={.repeater=&child};
    struct phy parent={&p};
    const enum phy_mode device=PHY_MODE_USB_DEVICE, hostmode=PHY_MODE_USB_HOST;
    assert(!eusb2_repeater_init(&child));
    assert(!snps_eusb2_hsphy_set_mode(&parent,device,0));
    for (int side=0; side<2; ++side) {
        enum phy_mode from=side ? hostmode : device, to=side ? device : hostmode;
        struct regmap before=m;
        for (unsigned i=1; i<=21; ++i) {
            m=before;
            if (i<=14) m.fail_read=m.reads+i;
            else m.fail_write=m.writes+i-14;
            assert(snps_eusb2_hsphy_set_mode(&parent,to,0)==-EIO);
            assert(p.mode==from && r.mode==from && !memcmp(before.reg,m.reg,sizeof(m.reg)));
        }
        m=before;
        assert(!snps_eusb2_hsphy_set_mode(&parent,to,0));
        assert(p.mode==to && r.mode==to);
        assert(m.reg[0xe8]==(side ? 3:67) && m.reg[0xed]==(side ? 4:68));
    }
    m.fail_write=m.writes+1;
    second_error=m.writes+2;
    assert(snps_eusb2_hsphy_set_mode(&parent,hostmode,0)==-EUCLEAN);
    assert(r.mode==PHY_MODE_INVALID && p.mode==PHY_MODE_INVALID);
    second_error=0;
    assert(!snps_eusb2_hsphy_set_mode(&parent,device,0));
    m.fail_write=m.writes+3; /* first tuning field */
    m.fail_read=m.reads+10;  /* first rollback readback */
    assert(snps_eusb2_hsphy_set_mode(&parent,hostmode,0)==-EUCLEAN);
    assert(r.mode==PHY_MODE_INVALID && p.mode==PHY_MODE_INVALID);
    struct dwc3 d={.usb2_generic_phy={&parent},.num_usb2_ports=1};
    struct work_struct w={&d};
    for (unsigned role=1; role<=2; ++role) {
        d.desired_dr_role=role;
        unsigned previous=d.current_dr_role;
        fail_pm=true;
        __dwc3_set_mode(&w);
        assert(d.current_dr_role==previous && !pm && host==(previous==1));
        fail_pm=false;
        m.fail_write=m.writes+2;
        __dwc3_set_mode(&w);
        assert(!host && !gadget && !buffers && !pm && !d.current_dr_role);
        if (role==2) {
            fail_reset=true;
            __dwc3_set_mode(&w);
            assert(!gadget && !buffers && !pm && !d.current_dr_role);
            fail_reset=false;
        }
        fail_start=true;
        __dwc3_set_mode(&w);
        assert(!host && !gadget && !buffers && !pm && !d.current_dr_role);
        assert(role!=1 || !d.xhci);
        fail_start=false;
        __dwc3_set_mode(&w);
        assert(d.current_dr_role==role && !pm);
        assert(host==(role==1) && buffers==(role==2) && gadget==(role==2));
    }
    assert(!eusb2_repeater_exit(&child) && !balance);
    puts("PASS 42 register faults, rollback write/read errors, SNPS cache, PM/reset/host/gadget failures and same-role retry");
}
"""
with tempfile.TemporaryDirectory() as tmp:
    exe = Path(tmp) / 'roles'
    subprocess.run(['aarch64-linux-gnu-gcc', '-Wall', '-Werror', '-O2', '-static', '-x', 'c', '-', '-o', exe],
                   input=code, text=True, check=True)
    subprocess.run(['qemu-aarch64-static', exe], check=True, timeout=30)
