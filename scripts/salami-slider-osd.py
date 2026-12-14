#!/usr/bin/python3
"""Display feedbackd profile changes without generating notification sounds."""
from gi.repository import Gio, GLib


PROFILES = {
    "silent": ("静音", "audio-volume-muted-symbolic"),
    "quiet": ("振动", "phone-symbolic"),
    "full": ("响铃", "audio-volume-high-symbolic"),
}


def changed(bus, sender, path, interface, signal, parameters):
    _, values, _ = parameters.unpack()
    profile = values.get("Profile")
    if profile not in PROFILES:
        return
    label, icon = PROFILES[profile]
    options = {"label": GLib.Variant("s", label), "icon": GLib.Variant("s", icon)}
    try:
        bus.call_sync("org.gnome.Shell", "/org/gnome/Shell", "org.gnome.Shell",
                      "ShowOSD", GLib.Variant("(a{sv})", (options,)), None,
                      Gio.DBusCallFlags.NO_AUTO_START, 1500, None)
    except GLib.Error as error:
        # The graphical session may still be starting or shutting down.
        print(f"Phosh OSD unavailable: {error.message}", flush=True)


if __name__ == "__main__":
    session = Gio.bus_get_sync(Gio.BusType.SESSION, None)
    session.signal_subscribe("org.sigxcpu.Feedback", "org.freedesktop.DBus.Properties",
                             "PropertiesChanged", "/org/sigxcpu/Feedback",
                             "org.sigxcpu.Feedback", Gio.DBusSignalFlags.NONE, changed)
    GLib.MainLoop().run()
