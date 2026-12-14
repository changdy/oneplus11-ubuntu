import json
from pathlib import Path
import struct
import subprocess
import sys
import time


DATA = Path('/usr/lib/python3/dist-packages/ssc_server/data')
BACKLIGHT = Path('/sys/class/backlight/salami-fixture/actual_brightness')
SENSOR = 'net.hadess.SensorProxy'
DISPLAY = 'org.gnome.Mutter.DisplayConfig'
UPRIGHT = [0.0, -9.81, 0.0]
LEFT = [9.81, 0.0, 0.0]


def set_measurement(sensor, property_name, sample):
    path = DATA / f'sensor-{sensor}.json'
    data = json.loads(path.read_text())
    measurement = data['measurements'][0]
    measurement[property_name] = sample
    data['measurements'] = [measurement]
    temporary = path.with_suffix('.new')
    temporary.write_text(json.dumps(data))
    temporary.replace(path)


def set_light(lux):
    set_measurement('light', 'intensity', [lux, lux * 2])


def wait_value(description, read, expected, tolerance=0):
    deadline = time.monotonic() + 45
    while time.monotonic() < deadline:
        observed = read()
        if observed == expected or (tolerance and abs(observed - expected) <= tolerance):
            print(f'SSC Phosh {description} = {observed}', flush=True)
            return observed
        time.sleep(0.5)
    raise AssertionError(f'{description}: expected {expected}, last observed {observed}')


def brightness():
    return int(BACKLIGHT.read_text())


def check_output_size(expected):
    png = subprocess.check_output(['grim', '-o', 'HEADLESS-1', '-'], timeout=20)
    assert png[:8] == b'\x89PNG\r\n\x1a\n', png[:24]
    size = struct.unpack('>II', png[16:24])
    assert size == expected, size
    print(f'SSC Phosh compositor capture {size[0]} x {size[1]}', flush=True)


def verify():
    import dbus
    from activate_torch import activate, click, maximum, wait_brightness, wait_torch

    system = dbus.SystemBus()
    session = dbus.SessionBus()
    if Path('/fixture/ssc-udev-autostart').exists():
        wait_value('proxy owner after Phosh startup', lambda: system.name_has_owner(SENSOR), True)
    sensor = system.get_object(SENSOR, '/net/hadess/SensorProxy', introspect=False)
    props = dbus.Interface(sensor, 'org.freedesktop.DBus.Properties')
    output = session.get_object(DISPLAY, '/org/gnome/Mutter/DisplayConfig', introspect=False)
    display = dbus.Interface(output, DISPLAY)

    def transform():
        try:
            _, _, monitors, _ = display.GetCurrentState(timeout=12)
        except dbus.DBusException as error:
            if error.get_dbus_name() != 'org.freedesktop.DBus.Error.NoReply':
                raise
            return None
        return next(int(monitor[3]) for monitor in monitors if monitor[4])

    def orientation():
        return str(props.Get(SENSOR, 'AccelerometerOrientation', timeout=4))

    def lux():
        return float(props.Get(SENSOR, 'LightLevel', timeout=4))

    for position, vector, angle in (
        ('normal', UPRIGHT, 0),
        ('left-up', LEFT, 1),
        ('bottom-up', [0.0, 9.81, 0.0], 2),
        ('right-up', [-9.81, 0.0, 0.0], 3),
        ('normal', UPRIGHT, 0),
    ):
        set_measurement('accelerometer', 'acceleration', vector)
        wait_value('reported sensor orientation', orientation, position)
        wait_value(f'output transform for {position}', transform, angle)
        if position == 'left-up':
            check_output_size((960, 480))
    check_output_size((480, 960))

    wait_value('reported lux with torch off', lux, 8.0)
    # Phosh can round the simulated 0–100 scale by a single step.
    initial = wait_value('kernel backlight with torch off', brightness, 26, tolerance=1)
    click(240, 12)
    target = wait_torch()
    activate(target)
    wait_brightness(maximum)
    set_light(240.0)
    wait_value('reported lux with simulated reflected light', lux, 240.0)
    lit = wait_value('kernel backlight with simulated reflected light', brightness, 55, tolerance=1)
    assert lit > initial, (initial, lit)
    activate(target)
    wait_brightness(0)
    set_light(8.0)
    wait_value('reported lux after torch off', lux, 8.0)
    restored = wait_value('kernel backlight after torch off', brightness, 26, tolerance=1)
    assert abs(restored - initial) <= 1, (initial, restored)
    print('SALAMI_PHOSH_SENSORS_UI_PASS', flush=True)


if __name__ == '__main__':
    if sys.argv[1:] == ['--initial-samples']:
        set_measurement('accelerometer', 'acceleration', UPRIGHT)
        set_light(8.0)
    else:
        verify()
