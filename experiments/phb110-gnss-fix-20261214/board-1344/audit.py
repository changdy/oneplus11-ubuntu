"""Offline board comparison. Only process verified DTBs from the local PHB110 build."""
from pathlib import Path
import ctypes as c
import hashlib
import struct
import sys

lib = c.CDLL("libfdt.so.1")
lib.fdt_getprop.restype = c.c_void_p
lib.fdt_getprop.argtypes = (c.c_char_p, c.c_int, c.c_char_p, c.POINTER(c.c_int))
lib.fdt_node_offset_by_phandle.argtypes = (c.c_char_p, c.c_uint32)
lib.fdt_parent_offset.argtypes = (c.c_char_p, c.c_int)
lib.fdt_get_path.argtypes = (c.c_char_p, c.c_int, c.c_void_p, c.c_int)
lib.fdt_node_offset_by_compatible.argtypes = (c.c_char_p, c.c_int, c.c_char_p)
lib.fdt_next_node.argtypes = (c.c_char_p, c.c_int, c.c_void_p)


class Tree:
    def __init__(self, path):
        self.raw = Path(path).read_bytes()
        assert lib.fdt_check_header(self.raw) == 0

    def first(self, name, required=True):
        i = lib.fdt_node_offset_by_compatible(self.raw, -1, name.encode())
        assert not required or i >= 0, name
        return i

    def path(self, node):
        buf = c.create_string_buffer(1024)
        assert lib.fdt_get_path(self.raw, node, buf, len(buf)) == 0
        return buf.value.decode()

    def nodes(self):
        node = -1
        while True:
            node = lib.fdt_next_node(self.raw, node, None)
            if node < 0:
                break
            yield node

    def prop(self, node, key):
        n = c.c_int()
        ptr = lib.fdt_getprop(self.raw, node, key.encode(), c.byref(n))
        return c.string_at(ptr, n.value) if ptr else None

    def text(self, node, key):
        val = self.prop(node, key)
        return val.rstrip(b'\0').replace(b'\0', b' ').decode() if val else ''

    def numbers(self, node, key):
        val = self.prop(node, key)
        return struct.unpack('>' + 'I' * (len(val)//4), val) if val else ()

    def deref(self, handle):
        off = lib.fdt_node_offset_by_phandle(self.raw, handle)
        assert off >= 0
        return off

    def resource(self, node, supply):
        reg = self.deref(self.numbers(node, supply)[0])
        return self.text(lib.fdt_parent_offset(self.raw, reg), "qcom,resource-name")

    def ranges(self, handles):
        return [self.numbers(self.deref(h), "reg") for h in handles]


def report_stock(tree):
    assert 'kalama' in tree.text(0, 'model').lower()
    m = tree.first('qcom,kalama-modem-pas')
    rf = tree.first('oplus,rf_cable')
    wlan = tree.first('oplus,wlan-wsa',False)
    pin = tree.deref(tree.numbers(rf, 'pinctrl-0')[0])
    cfg = lib.fdt_subnode_offset(tree.raw, pin, b"config")
    assert cfg >= 0
    assert tree.text(cfg, 'pins') == 'gpio51'
    assert tree.prop(cfg, 'input-enable') == b'' and tree.prop(cfg, 'bias-pull-up') == b''
    memory = tree.ranges(tree.numbers(m, 'memory-region')[:2] + tree.numbers(m,'mpss_dsm_mem_reg'))
    assert tree.text(m,'clock-names') == 'xo'
    l8 = [n for n in tree.nodes() if tree.text(n, 'regulator-name') == 'pm_humu_l8']
    assert len(l8) == 1 and tree.prop(l8[0], 'regulator-always-on') == b''
    return (tree.resource(m, "cx-supply"), tree.resource(m, "mx-supply"),
            tree.numbers(rf, 'rf,cable0-gpio')[1], tree.numbers(wlan,'wlan-wsa-gpio')[1] if wlan>=0 else None,
            tree.resource(wlan, "vdd-supply") if wlan>=0 else None, memory)


def check_linux(path, expected):
    tree = Tree(path)
    m = tree.first("qcom,sm8550-mpss-pas")
    assert tree.text(m, 'status') == 'okay' and tree.text(m, 'clock-names') == 'xo'
    assert tree.text(m, "power-domain-names") == "cx mss"
    assert tree.numbers(m, "power-domains")[1::2] == (0, 12)
    assert tree.ranges(tree.numbers(m, "memory-region")) == expected
    assert tree.first("oplus,rf_cable", False) < 0 and tree.first("oplus,wlan-wsa", False) < 0
    print(path, hashlib.sha256(tree.raw).hexdigest())
    print('  modem', tree.text(m, "firmware-name"), "cx=0 mss=12 xo and 3 matching regions")
    for node in tree.nodes():
        if tree.text(node, "pins") in ("gpio51", "gpio98"):
            print(" ", tree.path(node), tree.text(node, 'pins'), tree.text(node, 'function'))
        if tree.text(node, 'regulator-name') in ('salami-l8b', 'salami-l15b'):
            print(" ", tree.path(node), tree.text(node, 'regulator-name'))
    return tree.raw


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit('Run without -O')
    root = Path(sys.argv[1])
    expected = None
    for base in range(1,5):
        for overlay in (2,3,8):
            path = 'board%d-%d.dtb' % (base,overlay)
            assert 22811 in Tree('o%d.dtbo' % overlay).numbers(0, 'oplus,project-id')
            current = report_stock(Tree(path))
            print(path, *current[:5])
            if expected is None:
                expected = current
            assert current[:3] == expected[:3] and current[-1] == expected[-1]
    print('MPSS, MPSS_DTB and MPSS_DSM (base, size):', [(hex(a[1]),hex(a[3])) for a in expected[-1]])
    dt = check_linux(root/'salami.dtb', expected[-1])
    im = (root/'boot-userdata.img').read_bytes()
    assert hashlib.sha256(im).hexdigest()=='cf08fba56d73bfd83775a9b5024257a1fdabde0c12818faf3844eca1898d2071'
    size=struct.unpack_from('<I',im,8)[0]
    assert im[4096:4096+size].endswith(dt)
    print('Installed boot image digest and appended DTB match')
    check_linux(sys.argv[2],expected[-1])
    print('PASS: comparison only, does not measure voltages or GNSS reception')
