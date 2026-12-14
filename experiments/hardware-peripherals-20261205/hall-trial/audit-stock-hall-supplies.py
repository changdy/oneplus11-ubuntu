import contextlib
import hashlib
import io
from pathlib import Path
import runpy
import struct
import sys


with contextlib.redirect_stdout(io.StringIO()):
    stock = runpy.run_path('build/field-hardware-20261205T0004Z/stock.py')

project_id = (22811).to_bytes(4, 'big')
print('dtbo_a SHA-256', hashlib.sha256(stock['raw']).hexdigest())
count = 0
for index in range(stock['n']):
    size, offset = struct.unpack_from('>II', stock['raw'], stock['off'] + index * stock['esz'])
    nodes = stock['nodes'](stock['raw'][offset:offset + size])
    projects = list(struct.iter_unpack('>4s', nodes[''].get('oplus,project-id', b'')))
    if (project_id,) not in projects:
        continue
    count += 1
    fixups = {
        where: label
        for label, data in nodes.get('/__fixups__', {}).items()
        for where in data.rstrip(b'\0').decode().split('\0')
    }
    print('DTBO', index)
    addresses = set()
    for path, props in nodes.items():
        compatible = props.get('compatible', b'').rstrip(b'\0')
        if not compatible.startswith((b'oplus,hall-ist8801,', b'oplus,hall-mxm1120,')):
            continue
        address, = struct.unpack('>I', props['reg'])
        addresses.add(address)
        gpio = struct.unpack('>III', props['dhall,irq-gpio'])[1]
        local = nodes.get(f'/__local_fixups__{path}', {})
        supplies = []
        for prop in ('vdd-supply', 'vio-supply'):
            raw, = struct.unpack('>I', props[prop])
            supply = fixups.get(f'{path}:{prop}:0', 'unresolved')
            if prop in local:
                supply = 'overlay-local'
            supplies.append(f'{prop}={raw:#010x}/{supply}')
        print(f'  {address:#04x} {compatible.decode()} GPIO{gpio} {" ".join(supplies)}')
    assert addresses == {0x0c, 0x0d, 0x18, 0x19}, addresses
    for path, props in nodes.items():
        if not any(state in path for state in ('uphall_tri_state_key_active', 'downhall_tri_state_key_active')):
            continue
        for key in ('pins', 'function', 'bias-pull-up', 'bias-pull-down', 'bias-disable', 'input-enable'):
            if key in props:
                print(f'  {path.rsplit("/", 1)[-1]} {key} {props[key].rstrip(bytes(1)).decode()}')
assert count > 0
print('PHB110 project entries:', count)

if len(sys.argv) == 2:
    tree = stock['nodes'](Path(sys.argv[1]).read_bytes())
    bus = '/soc@0/geniqup@8c0000/i2c@884000'
    regulators = '/soc@0/rsc@17a00000/regulators-0'
    tlmm = '/soc@0/pinctrl@f100000'

    def cell(integer):
        return struct.pack('>I', integer)

    assert tree[bus]['status'] == b'okay\0'
    assert tree[bus]['clock-frequency'] == cell(400000)
    for rail, voltage in [('ldo1', 1800000), ('ldo2', 3008000)]:
        supply = tree[f'{regulators}/{rail}']
        assert supply['regulator-min-microvolt'] == cell(voltage)
        assert supply['regulator-max-microvolt'] == cell(voltage)
    automatic = '/hall-identify' in tree and 'hall-clients' in tree['/hall-identify']
    if '/hall-identify' in tree:
        props = tree['/hall-identify']
        assert props['compatible'] == b'salami,hall-identify\0'
        assert props['i2c-bus'] == tree[bus]['phandle']
        assert props['vdd-supply'] == tree[f'{regulators}/ldo2']['phandle']
        assert props['vio-supply'] == tree[f'{regulators}/ldo1']['phandle']
        if not automatic:
            assert not any(path.startswith(bus + '/') for path in tree)
            print('Trial DTB identifies on I2C9 with L2B and L1B and no predeclared Hall clients')
            sys.exit(0)
        addresses = [0x18, 0x19, 0x0c, 0x0d]
        paths = [f'{bus}/hall-sensor@{address:x}' for address in addresses]
        assert props['hall-clients'] == b''.join(tree[path]['phandle'] for path in paths)
        assert set(paths) == {path for path in tree if path.startswith(bus + '/')}
        for address, role in [(0x18, 'down'), (0x19, 'up')]:
            branch = tree[f'{bus}/hall-sensor@{address:x}']
            assert branch['reg'] == cell(address)
            assert branch['compatible'] == f'oplus,hall-ist8801,{role}\0'.encode()
            assert branch['vdd-supply'] == tree[f'{regulators}/ldo2']['phandle']
            assert branch['vio-supply'] == tree[f'{regulators}/ldo1']['phandle']
        print('Trial DTB maps the four I2C9 clients in identifier order before driver selection')
    for address, role, pin in [(0x0c, 'down', 17), (0x0d, 'up', 14)]:
        props = tree[f'{bus}/hall-sensor@{address:x}']
        state = tree[f'{tlmm}/mxm1120-{role}-state']
        assert props['compatible'] == f'oplus,hall-mxm1120,{role}\0'.encode()
        assert props['reg'] == cell(address)
        assert props['interrupt-parent'] == tree[tlmm]['phandle']
        assert props['interrupts'] == cell(pin) + cell(2)
        assert props['pinctrl-0'] == state['phandle']
        assert state['pins'] == f'gpio{pin}\0'.encode()
        assert state['function'] == b'gpio\0' and 'bias-pull-up' in state
        assert props['vdd-supply'] == tree[f'{regulators}/ldo2']['phandle']
        assert props['vio-supply'] == tree[f'{regulators}/ldo1']['phandle']
        print(f'Trial DTB MXM1120 {role} I2C9 {address:#04x} TLMM GPIO {pin} falling VDD 3008000 uV VIO 1800000 uV')
    for path, properties in tree.items():
        if not automatic and path.startswith(bus + '/'):
            assert b'oplus,hall-ist8801' not in properties.get('compatible', b'')
