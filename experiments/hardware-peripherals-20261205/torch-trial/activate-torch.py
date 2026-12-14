from pathlib import Path
import subprocess
import time

import pyatspi


primary = Path('/sys/class/leds/white:flash/brightness')
legacy = Path('/sys/class/leds/white:flash-0/brightness')
pmic = Path('/sys/module/salami_torch_pmic/parameters/state')
maximum = int(primary.with_name('max_brightness').read_text())


def pointer(*args):
    subprocess.run(['wlrctl', 'pointer', *map(str, args)], check=True, timeout=5)


def click(x, y):
    pointer('move', -2000, -2000)
    pointer('move', x, y)
    pointer('click', 'left')


def walk(node, ancestry=(), depth=0):
    if node is None or depth > 25:
        return
    yield node, ancestry
    for child in node:
        yield from walk(child, ancestry + (node,), depth + 1)


def find_torch():
    for node, ancestors in walk(pyatspi.Registry.getDesktop(0)):
        name = (node.name or '').lower()
        if 'torch' not in name and 'flashlight' not in name:
            continue
        for candidate in (node,) + tuple(reversed(ancestors)):
            if not candidate.getState().contains(pyatspi.STATE_SHOWING):
                continue
            try:
                action = candidate.queryAction()
            except NotImplementedError:
                continue
            for index in range(action.nActions):
                if action.getName(index).lower() in ('click', 'press', 'activate'):
                    return candidate, action, index
    return None


def wait_torch():
    for _ in range(60):
        target = find_torch()
        if target:
            return target
        time.sleep(0.2)
    for node, ancestors in walk(pyatspi.Registry.getDesktop(0)):
        if len(ancestors) <= 12 and node.getState().contains(pyatspi.STATE_SHOWING):
            print(f'{" " * len(ancestors)}{node.getRoleName()} {node.name!r}', flush=True)
    raise AssertionError('The open Phosh quick settings did not expose a Torch action')


def activate(target):
    node, action, index = target
    print(f'Invoking actual Phosh {node.getRoleName()} action {action.getName(index)!r}',
          flush=True)
    assert action.doAction(index)


def wait_brightness(expected):
    state = 'module=80 channels=03 resolution=03 target=31/31' if expected else 'module=00 channels=00'
    for _ in range(60):
        assert int(legacy.read_text()) == 0
        if int(primary.read_text()) == expected:
            if pmic.exists():
                readback = pmic.read_text().strip()
                if not readback.startswith(state):
                    time.sleep(0.2)
                    continue
                print(f'Phosh PMIC readback {readback}', flush=True)
            print(f'Phosh LED brightness {expected}, legacy LED remains at zero', flush=True)
            return
        time.sleep(0.2)
    readback = f', PMIC readback {pmic.read_text().strip()}' if pmic.exists() else ''
    raise AssertionError(f'Unexpected torch brightness {primary.read_text().strip()}{readback}')


if __name__ == '__main__':
    assert int(primary.read_text()) == 0 and int(legacy.read_text()) == 0
    click(240, 12)
    target = wait_torch()
    activate(target)
    wait_brightness(maximum)
    activate(target)
    wait_brightness(0)
    print('SALAMI_TORCH_PHOSH_UI_PASS', flush=True)
