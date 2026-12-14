import dbus
import dbus.mainloop.glib
import dbus.service
from gi.repository import GLib


class SensorPolicy(dbus.service.Object):
    @dbus.service.method('org.freedesktop.PolicyKit1.Authority',
                         in_signature='(sa{sv})sa{ss}us', out_signature='(bba{ss})')
    def CheckAuthorization(self, subject, action, details, flags, cancellation_id):
        print(f'Fixture policy handled {action}', flush=True)
        return (action == 'net.hadess.SensorProxy.claim-sensor', False, {})


dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)
bus = dbus.SystemBus()
name = dbus.service.BusName('org.freedesktop.PolicyKit1', bus)
policy = SensorPolicy(name, '/org/freedesktop/PolicyKit1/Authority')
GLib.MainLoop().run()
