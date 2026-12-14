from pathlib import Path
import subprocess
import time

import pyatspi

from activate_torch import activate, click, maximum, wait_brightness, wait_torch, walk
from verify_phosh_haptic import counts, interface, observe, profile_path, properties


position = Path('/sys/module/salami_hall_fixture/parameters/position')
device = Path('/run/salami-slider-device').read_text().strip()


def wait_profile(expected):
    for _ in range(36):
        returned = subprocess.check_output(
            ['gdbus', 'call', *profile_path, '--method', f'{properties}.Get',
             interface, 'Profile'], text=True, timeout=5
        )
        if f"'{expected}'" in returned:
            return
        time.sleep(0.3)
    raise AssertionError(f'Hall position {position.read_text().strip()} did not produce {expected}: {returned}')


def wait_label(expected, label=None):
    for _ in range(30):
        if label is not None:
            if label.name == expected and label.getState().contains(pyatspi.STATE_SHOWING):
                return label
        else:
            for node, _ in walk(pyatspi.Registry.getDesktop(0)):
                if node.name == expected and node.getState().contains(pyatspi.STATE_SHOWING):
                    return node
        time.sleep(0.2)
    raise AssertionError(f'Phosh quick settings did not expose feedback label {expected}')


pid = int(subprocess.check_output(
    ['systemctl', '--user', 'show', 'fbd-alert-slider.service', '-p', 'MainPID', '--value'],
    text=True, timeout=5
))
assert pid > 0
assert any(fd.readlink() == Path(device) for fd in Path(f'/proc/{pid}/fd').iterdir() if fd.is_symlink())
assert position.read_text().strip() == '0'
wait_profile('silent')
assert counts()[0] == 0
print(f'Packaged fbd-alert-slider service opened {device} and read the initial silent position', flush=True)

click(240, 12)
torch = wait_torch()
feedback = wait_label('Silent')
for index, profile, label, brightness in [
    (0, 'silent', 'Silent', maximum),
    (1, 'quiet', 'Quiet', 0),
    (2, 'full', 'On', maximum),
    (0, 'silent', 'Silent', 0),
]:
    if int(position.read_text()) != index:
        position.write_text(f'{index}\n')
    wait_profile(profile)
    wait_label(label, feedback)
    # Isolate the short acknowledgement from the helper from the UI click.
    time.sleep(0.75)
    before = counts()
    activate(torch)
    wait_brightness(brightness)
    plays, _, erases = observe(before, profile != 'silent')
    print(f'Phosh slider position {index}: {profile}, label {label!r}, button plays={plays} erases={erases}',
          flush=True)
print('SALAMI_PHOSH_SLIDER_UI_PASS', flush=True)
