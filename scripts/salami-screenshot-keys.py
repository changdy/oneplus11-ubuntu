#!/usr/bin/python3
"""Turn the two Salami button events into Phosh's screenshot shortcut."""

from contextlib import ExitStack, closing
from operator import attrgetter
from select import select
from time import monotonic

from evdev import InputDevice, UInput, ecodes as key


BUTTONS = {
    "/dev/input/salami-power": key.KEY_POWER,
    "/dev/input/salami-volume-down": key.KEY_VOLUMEDOWN,
}
CHORD_WINDOW = 0.150
# Phosh reads the Ubuntu org.gnome.shell.keybindings screenshot binding.
SCREENSHOT = (
    (key.KEY_LEFTSHIFT, 1),
    (key.KEY_SYSRQ, 1),
    (key.KEY_SYSRQ, 0),
    (key.KEY_LEFTSHIFT, 0),
)


class ScreenshotChord:
    def __init__(self, emit):
        self.emit = emit
        self.pressed = set()
        self.pending = None
        self.deadline = 0.0
        self.consuming = False

    def flush(self):
        if self.pending is not None:
            self.emit(self.pending, 1)
            self.pending = None

    def timeout(self, now):
        if self.pending is None:
            return None
        return max(0, self.deadline - now)

    def handle(self, code, value, now):
        if self.timeout(now) == 0:
            self.flush()

        if value == 1 and code not in self.pressed:
            self.pressed.add(code)
            if self.consuming:
                return
            if self.pending is not None:
                self.pending = None
                self.consuming = True
                for event in SCREENSHOT:
                    self.emit(*event)
            elif len(self.pressed) == 1:
                self.pending = code
                self.deadline = now + CHORD_WINDOW
            else:
                self.emit(code, 1)
        elif value == 0 and code in self.pressed:
            self.pressed.remove(code)
            if self.consuming:
                self.consuming = bool(self.pressed)
            else:
                self.flush()
                self.emit(code, 0)
        elif value == 2 and code in self.pressed and not self.consuming:
            if self.pending != code:
                self.emit(code, 2)


def main():
    with ExitStack() as stack:
        devices = {}
        for path, code in BUTTONS.items():
            device = stack.enter_context(closing(InputDevice(path)))
            if device.capabilities().get(key.EV_KEY) != [code]:
                raise RuntimeError(f"Unexpected key capabilities on {path}")
            devices[device.fd] = (device, code)

        output = stack.enter_context(
            UInput(
                {key.EV_KEY: [*BUTTONS.values(), key.KEY_LEFTSHIFT, key.KEY_SYSRQ]},
                name="Salami shortcut buttons",
                bustype=key.BUS_HOST,
            )
        )

        def emit(code, value):
            output.write(key.EV_KEY, code, value)
            output.syn()

        for device, _ in devices.values():
            if device.active_keys():
                raise RuntimeError(f"A key is held on {device.path}")
            stack.enter_context(device.grab_context())

        chord = ScreenshotChord(emit)
        while True:
            ready, _, _ = select(devices, [], [], chord.timeout(monotonic()))
            if not ready:
                chord.flush()
            events = []
            for fd in ready:
                device, code = devices[fd]
                for event in device.read():
                    if event.type == key.EV_SYN and event.code == key.SYN_DROPPED:
                        raise RuntimeError(f"Lost input events on {device.path}")
                    if event.type == key.EV_KEY and event.code == code:
                        events.append(event)
            for event in sorted(events, key=attrgetter("sec", "usec")):
                chord.handle(event.code, event.value, monotonic())


if __name__ == "__main__":
    main()
