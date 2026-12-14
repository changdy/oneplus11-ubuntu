from pathlib import Path
from runpy import run_path
from sys import modules
from types import ModuleType, SimpleNamespace


module = ModuleType("evdev")
module.InputDevice = module.UInput = None
module.ecodes = SimpleNamespace(KEY_POWER=116, KEY_VOLUMEDOWN=114, KEY_SYSRQ=99, KEY_LEFTSHIFT=42)
modules["evdev"] = module
power, vol = 116, 114
root = Path(__file__).resolve().parents[2]
helper = run_path(root / "scripts/salami-screenshot-keys.py")
shortcut = list(helper["SCREENSHOT"])


def run(*events):
    output = []
    chord = helper["ScreenshotChord"](lambda code, value: output.append((code, value)))
    for time, code, value in events:
        chord.handle(code, value, time)
    return output


for first, second in [(power, vol), (vol, power)]:
    assert run((0, first, 1), (.04, second, 1), (.08, first, 0), (.1, second, 0)) == shortcut
    assert run((0, first, 1), (.04, second, 1), (.08, first, 0), (.1, first, 1),
               (2., second, 2), (3., second, 0), (4., first, 0)) == shortcut
    assert run((0, first, 1), (.02, first, 0), (.04, second, 1), (.08, second, 0)) == [
        (first, 1), (first, 0), (second, 1), (second, 0),
    ]
    assert run((0, first, 1), (.16, second, 1), (.2, second, 0), (.3, first, 0)) == [
        (first, 1), (second, 1), (second, 0), (first, 0),
    ]
print("Both input orders, release/hold, repeats, non-overlap and late presses passed")
