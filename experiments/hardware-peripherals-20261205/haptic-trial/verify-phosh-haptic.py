from pathlib import Path
import subprocess
import time

from activate_torch import activate, click, legacy, maximum, primary, wait_brightness, wait_torch


parameter_root = Path('/sys/module/salami_haptic_fixture/parameters')
profile_path = ['--session', '--dest', 'org.sigxcpu.Feedback', '--object-path', '/org/sigxcpu/Feedback']
properties = 'org.freedesktop.DBus.Properties'
interface = 'org.sigxcpu.Feedback'


def set_profile(profile):
    subprocess.run(
        ['gdbus', 'call', *profile_path, '--method', f'{properties}.Set',
         interface, 'Profile', f"<'{profile}'>"],
        check=True, timeout=12
    )
    value = subprocess.check_output(
        ['gdbus', 'call', *profile_path, '--method', f'{properties}.Get',
         interface, 'Profile'], text=True, timeout=5
    )
    assert f"'{profile}'" in value, value


def counts():
    return tuple(int((parameter_root / name).read_text()) for name in ('plays', 'stops', 'erases'))


def observe(before, expected_play):
    if not expected_play:
        time.sleep(1)
        assert counts() == before, (before, counts())
        return (0, 0, 0)
    for _ in range(60):
        delta = tuple(after - initial for after, initial in zip(counts(), before))
        if delta[0] == 1 and delta[1] >= 1 and delta[2] == 1:
            return delta
        assert delta[0] <= 1 and delta[2] <= 1, delta
        time.sleep(0.1)
    raise AssertionError(f'Play or cleanup of feedback did not finish, before {before}, after {counts()}')


if __name__ == '__main__':
    assert int(primary.read_text()) == 0 and int(legacy.read_text()) == 0
    click(240, 12)
    target = wait_torch()
    time.sleep(0.5)
    for profile, brightness in [('full', maximum), ('quiet', 0), ('silent', maximum)]:
        set_profile(profile)
        before = counts()
        activate(target)
        wait_brightness(brightness)
        plays, stops, erases = observe(before, profile != 'silent')
        print(f'Phosh haptic {profile}: plays={plays} stops={stops} erases={erases}', flush=True)
    activate(target)
    wait_brightness(0)
    print('SALAMI_HAPTIC_PHOSH_UI_PASS', flush=True)
