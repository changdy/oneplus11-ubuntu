#!/usr/bin/python3
"""Open the voice path only for an answered, explicitly selected outgoing call."""
from pathlib import Path
import re
import signal
import subprocess
import time

from gi.repository import Gio, GLib

MM = 'org.freedesktop.ModemManager1'
ROOT = '/org/freedesktop/ModemManager1'
CALL = MM + '.Call'
VOICE = MM + '.Modem.Voice'
PROPERTIES = 'org.freedesktop.DBus.Properties'
OBJECTS = 'org.freedesktop.DBus.ObjectManager'
STATES = ('unknown', 'dialing', 'ringing-out', 'ringing-in', 'active', 'held', 'waiting', 'terminated')


def log(message):
    print(f'{time.monotonic():.2f} CARRIER_CALL {message}', flush=True)


class Observer:
    def __init__(self, bus, audio='/usr/lib/salami/voice-audio', number_file='/run/salami-voice-ram/dial-number'):
        self.bus = bus
        self.audio = audio
        self.number_file = Path(number_file)
        self.selected = None
        self.last = None
        self.child = None
        self.ids = [
            bus.signal_subscribe(MM, VOICE, 'CallAdded', None, None, 0, self.added),
            bus.signal_subscribe(MM, VOICE, 'CallDeleted', None, None, 0, self.removed),
            bus.signal_subscribe(MM, PROPERTIES, 'PropertiesChanged', None, CALL, 0, self.properties),
            bus.signal_subscribe(MM, CALL, 'StateChanged', None, None, 0, self.changed),
        ]

    def inspect_call(self, owner, path):
        if self.selected is not None or not re.fullmatch(ROOT + r'/Call/[0-9]+', path):
            return
        try:
            props, = self.bus.call_sync(owner, path, PROPERTIES, 'GetAll', GLib.Variant('(s)', (CALL,)),
                                        None, Gio.DBusCallFlags.NO_AUTO_START, 2000).unpack()
        except GLib.Error:
            # A short call may have been deleted before its notification is dispatched.
            return
        if props.get('Direction') != 2 or props.get('State') == 7:
            return
        try:
            with self.number_file.open('rb') as source:
                raw = source.read(20)
            if len(raw) == 20:
                return
            target = raw.rstrip(b'\r\n').decode('ascii')
        except (OSError, UnicodeError):
            return
        if not re.fullmatch(r'(?:10000|\+?[0-9]{8,15})', target):
            return
        def local(value):
            return value[3:] if re.fullmatch(r'\+861[0-9]{10}', value) else value
        if local(target) != local(props.get('Number') or ''):
            return
        self.selected = (owner, path)
        log(f'observed selected outgoing call on {path}')
        self.state(props.get('State', 0), props.get('StateReason', 0))

    def state(self, value, reason):
        if not 0 <= value < len(STATES) or self.last == (value, reason):
            return
        self.last = (value, reason)
        log(f'state={STATES[value]} reason={reason}')
        if value == 4:
            if self.child is None or self.child.poll() is not None:
                self.child = subprocess.Popen([self.audio, '--active-call', self.selected[1], '--seconds', '120'])
        else:
            self.stop_audio()
        if value == 7:
            self.selected = self.last = None

    def stop_audio(self):
        if self.child is not None:
            if self.child.poll() is None:
                self.child.terminate()
            self.child.wait(timeout=10)
            self.child = None

    def added(self, bus, owner, obj, iface, member, args):
        path, = args.unpack()
        self.inspect_call(owner, path)

    def removed(self, bus, owner, obj, iface, member, args):
        path, = args.unpack()
        if self.selected == (owner, path):
            log('object removed')
            self.stop_audio()
            self.selected = self.last = None

    def changed(self, bus, owner, path, iface, member, args):
        if self.selected is None:
            self.inspect_call(owner, path)
        elif self.selected == (owner, path):
            _, state, reason = args.unpack()
            self.state(state, reason)

    def properties(self, bus, owner, path, iface, member, args):
        _, changed, invalidated = args.unpack()
        if self.selected is None and any(name in changed or name in invalidated for name in ('Number', 'Direction', 'State')):
            self.inspect_call(owner, path)

    def owner_changed(self, bus, sender, path, iface, member, args):
        _, old, new = args.unpack()
        if self.selected and self.selected[0] == old and old != new:
            log('modem manager owner changed')
            self.stop_audio()
            self.selected = self.last = None
        if new and new != old:
            self.scan_modems(new)

    def scan_modems(self, owner):
        try:
            objects, = self.bus.call_sync(owner, ROOT, OBJECTS, 'GetManagedObjects', None, None,
                                          Gio.DBusCallFlags.NO_AUTO_START, 2000).unpack()
        except GLib.Error:
            return
        for interfaces in objects.values():
            for path in interfaces.get(VOICE, {}).get('Calls', []):
                self.inspect_call(owner, path)

    def start(self):
        self.ids.append(self.bus.signal_subscribe('org.freedesktop.DBus', 'org.freedesktop.DBus',
                            'NameOwnerChanged', '/org/freedesktop/DBus', MM, 0, self.owner_changed))
        try:
            reply = self.bus.call_sync('org.freedesktop.DBus', '/org/freedesktop/DBus', 'org.freedesktop.DBus',
                                       'GetNameOwner', GLib.Variant('(s)', (MM,)), None, 0, 1500)
            owner, = reply.unpack()
        except GLib.Error:
            return
        self.scan_modems(owner)

    def close(self):
        for subscription in self.ids:
            self.bus.signal_unsubscribe(subscription)
        self.stop_audio()


def main():
    loop = GLib.MainLoop()
    observer = Observer(Gio.bus_get_sync(Gio.BusType.SYSTEM))
    GLib.unix_signal_add(GLib.PRIORITY_DEFAULT, signal.SIGTERM, loop.quit)
    try:
        observer.start()
        log('listening for a call from the dialer')
        loop.run()
    finally:
        observer.close()


if __name__ == '__main__':
    main()
