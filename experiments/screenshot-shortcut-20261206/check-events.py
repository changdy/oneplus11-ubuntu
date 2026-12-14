from contextlib import closing
from pathlib import Path
from select import select
from struct import unpack
from time import monotonic, sleep

from evdev import InputDevice, ecodes as key, list_devices


inject = Path("/sys/devices/platform/salami-chord-fixture/send")
pictures = Path("/home/salami/Pictures/Screenshots")
phosh_log = Path("/run/salami-screenshot-fixture/phosh.log")


def press(index, value):
    inject.write_text(f"{index} {value}\n")


def find_output():
    for path in list_devices():
        device = InputDevice(path)
        if device.name == "Salami shortcut buttons":
            return device
        device.close()
    raise AssertionError("Missing virtual hardware-button device")


def receive(output):
    result = []
    while select([output], [], [], 0.25)[0]:
        result.extend((e.code, e.value) for e in output.read() if e.type == key.EV_KEY)
    return result


def wait_for(predicate, message):
    deadline = monotonic() + 90
    while not predicate():
        if monotonic() >= deadline:
            raise AssertionError(message)
        sleep(0.1)


def screenshots():
    return {path for path in pictures.glob("*.png") if path.stat().st_size >= 24}


with closing(find_output()) as output:
    pngs = screenshots()
    for first in (0, 1):
        copies = phosh_log.read_text(errors="replace").count("Updated clipboard")
        second = 1 - first
        press(first, 1)
        sleep(0.04)
        press(second, 1)
        if first == 0:
            sleep(2.3)
            press(first, 0)
            press(first, 1)
        press(second, 0)
        press(first, 0)
        events = receive(output)
        assert events == [
            (key.KEY_LEFTSHIFT, 1), (key.KEY_SYSRQ, 1),
            (key.KEY_SYSRQ, 0), (key.KEY_LEFTSHIFT, 0),
        ], events
        wait_for(lambda: len(screenshots()) > len(pngs), "Phosh did not save a screenshot")
        (new_png,) = screenshots() - pngs
        with new_png.open("rb") as image:
            header = image.read(24)
        assert header[:8] == b"\x89PNG\r\n\x1a\n"
        size = unpack(">II", header[16:24])
        assert all(size), size
        pngs.add(new_png)
        wait_for(lambda: phosh_log.read_text(errors="replace").count("Updated clipboard") > copies,
                 "Phosh did not complete the screenshot clipboard update")
        print(f"Chord order {first}, {second}: exactly one {size[0]}x{size[1]} PNG", flush=True)
        # The clipboard message precedes the desktop's notification and frame cleanup.
        sleep(15)

    log = phosh_log.read_text(errors="replace")
    assert "Power button long press detected" not in log
    assert "Power button released, activating screensaver" not in log
    press(1, 1)
    sleep(0.03)
    press(1, 0)
    assert receive(output) == [(key.KEY_VOLUMEDOWN, 1), (key.KEY_VOLUMEDOWN, 0)]
    print("Single volume-down press and release forwarded", flush=True)

    press(0, 1)
    try:
        wait_for(lambda: "Power button long press detected" in phosh_log.read_text(errors="replace"),
                 "Phosh did not handle the long power press")
    finally:
        press(0, 0)
    assert receive(output) == [(key.KEY_POWER, 1), (key.KEY_POWER, 0)]
    print("Phosh recognized the single long power press", flush=True)

    press(0, 1)
    sleep(0.03)
    press(0, 0)
    assert receive(output) == [(key.KEY_POWER, 1), (key.KEY_POWER, 0)]
    wait_for(lambda: "Power button released, activating screensaver" in phosh_log.read_text(errors="replace"),
             "Phosh did not handle the short power press")
    assert screenshots() == pngs
    print("Phosh recognized the single short power press", flush=True)
