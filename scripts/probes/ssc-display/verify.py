"""Drive libssc's QEMU-only server and check Phosh at the other end."""
import json
from pathlib import Path
import subprocess
import sys
import time

import dbus


DATA = Path("/usr/lib/python3/dist-packages/ssc_server/data")
BACKLIGHT = Path("/sys/class/backlight/salami-fixture/actual_brightness")
SENSOR = "net.hadess.SensorProxy"
DISPLAY = "org.gnome.Mutter.DisplayConfig"
POWER = "org.gnome.settings-daemon.plugins.power"
TOUCH = "org.gnome.settings-daemon.peripherals.touchscreen"


def inject(sensor, field, values):
    path = DATA / f"sensor-{sensor}.json"
    data = json.loads(path.read_text())
    sample = data["measurements"][0]
    sample[field] = values
    data["measurements"] = [sample]
    tmp = path.with_suffix(".new")
    tmp.write_text(json.dumps(data))
    tmp.replace(path)


def light(lux):
    inject("light", "intensity", [lux, lux * 2])


def gravity(x, y, z=0):
    # PHB110 SSC reports X/Y rotated 180 degrees from the screen. Feed raw
    # values and let the udev ACCEL_MOUNT_MATRIX flip X/Y back for Phosh.
    inject("accelerometer", "acceleration", [-x * 9.81, -y * 9.81, z * 9.81])


def check(label, read, expected, tolerance=0):
    deadline = time.monotonic() + 40
    while time.monotonic() < deadline:
        value = read()
        if value == expected or (tolerance and abs(value - expected) <= tolerance):
            print(f"SSC display {label} = {value}")
            return value
        time.sleep(0.4)
    raise AssertionError(f"{label} expected {expected}, got {value}")


def verify():
    sensor = dbus.SystemBus().get_object(SENSOR, "/net/hadess/SensorProxy")
    props = dbus.Interface(sensor, "org.freedesktop.DBus.Properties")
    output = dbus.SessionBus().get_object(DISPLAY, "/org/gnome/Mutter/DisplayConfig")
    display = dbus.Interface(output, DISPLAY)

    def transform():
        monitors = display.GetCurrentState(timeout=15)[2]
        return next(int(m[3]) for m in monitors if m[4])

    def brightness():
        return int(BACKLIGHT.read_text())

    def set_pref(schema, key, value):
        subprocess.run(["gsettings", "set", schema, key, value], check=True)
        time.sleep(1)

    for x, y, name, angle in [(0, -1, "normal", 0), (1, 0, "left-up", 1), (0, 1, "bottom-up", 2),
                              (-1, 0, "right-up", 3), (0, -1, "normal", 0)]:
        gravity(x, y)
        check("orientation", lambda: props.Get(SENSOR, "AccelerometerOrientation"), name)
        check("transform", transform, angle)
        if angle == 1:
            gravity(0, 0, 1)
            check("flat", lambda: props.Get(SENSOR, "AccelerometerTilt"), "face-up")
            assert transform() == angle, "flat device lost its landscape orientation"

    check("unit", lambda: props.Get(SENSOR, "LightLevelUnit"), "lux")
    for lux, target in [(8, 26), (240, 55), (8, 26)]:
        light(lux)
        check("lux", lambda: props.Get(SENSOR, "LightLevel"), lux)
        check("backlight", brightness, target, 1)

    set_pref(TOUCH, "orientation-lock", "true")
    set_pref(POWER, "ambient-enabled", "false")
    held = brightness()
    gravity(1, 0)
    light(240)
    for _ in range(8):
        time.sleep(0.75)
        assert transform() == 0 and brightness() == held, "manual settings overridden"
    print("SSC display manual settings held")
    set_pref(TOUCH, "orientation-lock", "false")
    set_pref(POWER, "ambient-enabled", "true")
    check("resumed transform", transform, 1)
    check("resumed backlight", brightness, 55, 1)


if __name__ == "__main__":
    if sys.argv[1:] == ["--init"]:
        light(8)
        gravity(0, -1)
    else:
        verify()
