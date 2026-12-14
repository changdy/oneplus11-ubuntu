#!/usr/bin/python3
"""Observe a dialer-originated 10000 call and open its voice path when answered."""
import re
import signal
import subprocess
import time

from gi.repository import Gio, GLib

MM = 'org.freedesktop.ModemManager1'
ROOT = '/org/freedesktop/ModemManager1'
CALL = MM + '.Call'
OBJECTS = 'org.freedesktop.DBus.ObjectManager'
STATES = ('unknown', 'dialing', 'ringing-out', 'ringing-in', 'active', 'held', 'waiting', 'terminated')


def log(message):
    print(f'{time.monotonic():.2f} CARRIER_CALL {message}', flush=True)


class Observer:
    def __init__(self, bus, audio='/usr/lib/salami/voice-audio'):
        self.bus = bus
        self.audio = audio
        self.selected = None
        self.last = None
        self.child = None
        self.ids = [
            bus.signal_subscribe(MM, OBJECTS, 'InterfacesAdded', ROOT, None, 0, self.added),
            bus.signal_subscribe(MM, OBJECTS, 'InterfacesRemoved', ROOT, None, 0, self.removed),
            bus.signal_subscribe(MM, CALL, 'StateChanged', None, None, 0, self.changed),
        ]

    def select(self, owner, path, interfaces):
        props = interfaces.get(CALL, {})
        if (self.selected is not None or props.get('Direction') != 2 or props.get('Number') != '10000'
                or not re.fullmatch(ROOT + r'/Call/[0-9]+', path)):
            return
        self.selected = (owner, path)
        log(f'observed outgoing 10000 on {path}')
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

    def stop_audio(self):
        if self.child is not None:
            if self.child.poll() is None:
                self.child.terminate()
            self.child.wait(timeout=10)
            self.child = None

    def added(self, bus, owner, obj, iface, member, args):
        path, interfaces = args.unpack()
        self.select(owner, path, interfaces)

    def removed(self, bus, owner, obj, iface, member, args):
        path, interfaces = args.unpack()
        if self.selected == (owner, path) and CALL in interfaces:
            log('object removed')
            self.stop_audio()
            self.selected = self.last = None

    def changed(self, bus, owner, path, iface, member, args):
        if self.selected == (owner, path):
            _, state, reason = args.unpack()
            self.state(state, reason)

    def owner_changed(self, bus, sender, path, iface, member, args):
        _, old, new = args.unpack()
        if self.selected and self.selected[0] == old and old != new:
            log('modem manager owner changed')
            self.stop_audio()
            self.selected = self.last = None

    def start(self):
        self.ids.append(self.bus.signal_subscribe('org.freedesktop.DBus', 'org.freedesktop.DBus',
                            'NameOwnerChanged', '/org/freedesktop/DBus', MM, 0, self.owner_changed))
        try:
            reply = self.bus.call_sync('org.freedesktop.DBus', '/org/freedesktop/DBus', 'org.freedesktop.DBus',
                                       'GetNameOwner', GLib.Variant('(s)', (MM,)), None, 0, 1500)
            owner, = reply.unpack()
            objects, = self.bus.call_sync(owner, ROOT, OBJECTS, 'GetManagedObjects', None, None,
                                          Gio.DBusCallFlags.NO_AUTO_START, 2000).unpack()
        except GLib.Error:
            return
        for path, interfaces in objects.items():
            self.select(owner, path, interfaces)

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
