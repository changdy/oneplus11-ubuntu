#!/usr/bin/env python3
"""Watch new ModemManager SMS objects without recording addresses or content."""

import argparse
from datetime import datetime, timezone
import json
import subprocess

from gi.repository import Gio, GLib


MODEM_MANAGER = "org.freedesktop.ModemManager1"
MESSAGING = f"{MODEM_MANAGER}.Modem.Messaging"
SMS = f"{MODEM_MANAGER}.Sms"
PROPERTIES = "org.freedesktop.DBus.Properties"
BUS_NAME = "org.freedesktop.DBus"
BUS_PATH = "/org/freedesktop/DBus"
STATES = ("unknown", "stored", "receiving", "received", "sending", "sent")
SAFE_PROPERTIES = ("State", "PduType", "DeliveryState")


def log(message):
    timestamp = datetime.now(timezone.utc).isoformat(timespec="seconds")
    print(f"{timestamp} {message}", flush=True)


class SmsMonitor:
    def __init__(self, bus):
        self.bus = bus
        self.messages = {}
        self.sequence = 0

    def get_property(self, path, name):
        try:
            reply = self.bus.call_sync(
                MODEM_MANAGER, path, PROPERTIES, "Get",
                GLib.Variant("(ss)", (SMS, name)), GLib.VariantType.new("(v)"),
                Gio.DBusCallFlags.NONE, 800, None,
            )
        except GLib.Error:
            return None
        return reply.get_child_value(0).get_variant().get_uint32()

    def report(self, path, fields):
        sequence, observed = self.messages[path]
        changes = {name: value for name, value in fields.items()
                   if value is not None and observed.get(name) != value}
        if not changes:
            return
        observed.update(changes)
        state = changes.get("State")
        if state is not None and state < len(STATES):
            changes["State"] = STATES[state]
        log(f"sms {sequence} " + " ".join(f"{name}={value}" for name, value in changes.items()))

    def message_signal(self, _bus, _sender, _modem, _iface, signal, parameters, _data=None):
        if signal == "Deleted":
            path = parameters.get_child_value(0).get_string()
            existing = self.messages.pop(path, None)
            if existing is not None:
                log(f"sms {existing[0]} removed")
            return

        path, received = parameters.unpack()
        if path in self.messages:
            return
        self.sequence += 1
        self.messages[path] = (self.sequence, {})
        direction = "network inbound" if received else "locally created"
        log(f"sms {self.sequence} {direction}")
        self.report(path, {name: self.get_property(path, name) for name in SAFE_PROPERTIES})

    def properties_changed(self, _bus, _sender, path, _iface, _signal, parameters, _data=None):
        if path not in self.messages:
            return
        updates = parameters.get_child_value(1)
        changed = {}
        for name in SAFE_PROPERTIES:
            value = updates.lookup_value(name, GLib.VariantType.new("u"))
            if value is not None:
                changed[name] = value.get_uint32()
        self.report(path, changed)


def observe_messages(timeout, on_ready=None):
    bus = Gio.bus_get_sync(Gio.BusType.SYSTEM, None)

    def current_owner():
        owner = bus.call_sync(
            BUS_NAME, BUS_PATH, BUS_NAME, "GetNameOwner",
            GLib.Variant("(s)", (MODEM_MANAGER,)), GLib.VariantType.new("(s)"),
            Gio.DBusCallFlags.NONE, 3000, None,
        )
        return owner.unpack()[0]

    original_owner = current_owner()
    response = subprocess.check_output(("mmcli", "-L", "-J"), text=True, timeout=8)
    modem, = json.loads(response)["modem-list"]
    monitor = SmsMonitor(bus)
    flags = Gio.DBusSignalFlags.NONE
    loop = GLib.MainLoop()
    invalidated = False

    def invalidate(message):
        nonlocal invalidated
        invalidated = True
        log(message)
        loop.quit()

    def watch_owner(_bus, _sender, _path, _iface, _signal, parameters, _data=None):
        _, old, new = parameters.unpack()
        if old == original_owner and new != original_owner:
            invalidate("ModemManager restarted or exited; this test window is inconclusive")

    def watch_modem(_bus, _sender, _path, _iface, _signal, parameters, _data=None):
        path, interfaces = parameters.unpack()
        if path == modem and any(interface in {MESSAGING, MODEM_MANAGER + ".Modem"} for interface in interfaces):
            invalidate("Modem disappeared from ModemManager; this test window is inconclusive")

    observers = [
        bus.signal_subscribe(MODEM_MANAGER, MESSAGING, name, modem, None,
                             flags, monitor.message_signal)
        for name in ("Added", "Deleted")
    ]
    observers.append(bus.signal_subscribe(
        MODEM_MANAGER, PROPERTIES, "PropertiesChanged", None, SMS, flags,
        monitor.properties_changed,
    ))
    observers.append(bus.signal_subscribe(
        BUS_NAME, BUS_NAME, "NameOwnerChanged", BUS_PATH, MODEM_MANAGER, flags, watch_owner,
    ))
    observers.append(bus.signal_subscribe(
        MODEM_MANAGER, "org.freedesktop.DBus.ObjectManager", "InterfacesRemoved",
        "/org/freedesktop/ModemManager1", None, flags, watch_modem,
    ))

    def stop():
        loop.quit()
        return GLib.SOURCE_REMOVE

    timeout_source = GLib.timeout_add_seconds(timeout, stop)
    bus.flush_sync(None)
    try:
        if current_owner() != original_owner:
            raise SystemExit("ModemManager changed before the observation started")
        log("watching new SMS objects")
        if on_ready is not None:
            on_ready()
        loop.run()
    finally:
        if GLib.MainContext.default().find_source_by_id(timeout_source) is not None:
            GLib.source_remove(timeout_source)
        for observer in observers:
            bus.signal_unsubscribe(observer)
        log(f"watch stopped after observing {monitor.sequence} new SMS object(s)")
    if invalidated:
        raise SystemExit(2)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--timeout", type=int, default=180, help="seconds to observe new objects")
    args = parser.parse_args()
    if args.timeout < 1:
        parser.error("--timeout must be positive")
    observe_messages(args.timeout)


if __name__ == "__main__":
    main()
