"""Run under a private dbus-run-session with the trial root's Python and GLib."""
from contextlib import redirect_stdout
import importlib.util
from io import StringIO
import os
from pathlib import Path
import time
from unittest.mock import patch

from gi.repository import Gio, GLib

here = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location('observer', here / 'observe-carrier-call.py')
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
listen = Gio.bus_get_sync(Gio.BusType.SESSION)
address = os.environ['DBUS_SESSION_BUS_ADDRESS']
assert address.startswith('unix:') and not os.environ.get('DBUS_SYSTEM_BUS_ADDRESS')
service = Gio.DBusConnection.new_for_address_sync(address,
            Gio.DBusConnectionFlags.AUTHENTICATION_CLIENT | Gio.DBusConnectionFlags.MESSAGE_BUS_CONNECTION)
context = GLib.MainContext.default()
path = module.ROOT + '/Call/2'
other = module.ROOT + '/Call/7'


def pump(duration=.15):
    deadline = time.monotonic() + duration
    while time.monotonic() < deadline:
        while context.pending():
            context.iteration(False)
        time.sleep(.003)


def emit(at, interface, signal, signature, args):
    service.emit_signal(None, at, interface, signal, GLib.Variant(signature, args))
    service.flush_sync()
    pump()


def add(obj, number, direction):
    props = {k: GLib.Variant(t, v) for k, t, v in (
        ('Number', 's', number), ('Direction', 'u', direction), ('State', 'u', 0), ('StateReason', 'u', 0))}
    emit(module.ROOT, module.OBJECTS, 'InterfacesAdded', '(oa{sa{sv}})', (obj, {module.CALL: props}))


output = StringIO()
with redirect_stdout(output), patch.object(module.subprocess, 'Popen') as spawn:
    observer = module.Observer(listen)
    observer.start()
    result = service.call_sync('org.freedesktop.DBus', '/org/freedesktop/DBus', 'org.freedesktop.DBus',
                'RequestName', GLib.Variant('(su)', (module.MM, 4)), None, 0, 1500)
    assert result.unpack() == (1,)
    pump()
    add(other, '5550100', 2)
    add(other, '10000', 1)
    emit(other, module.CALL, 'StateChanged', '(uuu)', (2, 4, 3))
    assert observer.selected is None and not spawn.called

    add(path, '10000', 2)
    for before, after in ((0, 1), (1, 2)):
        emit(path, module.CALL, 'StateChanged', '(uuu)', (before, after, 1))
    assert observer.selected == (service.get_unique_name(), path) and not spawn.called
    spawn.return_value.poll.return_value = None
    emit(path, module.CALL, 'StateChanged', '(uuu)', (2, 4, 3))
    spawn.assert_called_once_with(['/usr/lib/salami/voice-audio', '--active-call', path, '--seconds', '120'])
    emit(other, module.CALL, 'StateChanged', '(uuu)', (4, 7, 4))
    assert not spawn.return_value.terminate.called
    emit(path, module.CALL, 'StateChanged', '(uuu)', (4, 7, 4))
    spawn.return_value.terminate.assert_called_once()
    emit(module.ROOT, module.OBJECTS, 'InterfacesRemoved', '(oas)', (path, [module.CALL]))
    assert observer.selected is None
    observer.close()

log = output.getvalue()
assert '5550100' not in log and other not in log
for state in ('dialing', 'ringing-out', 'active', 'terminated'):
    assert f'state={state} ' in log
print('PASS: private D-Bus signals for 10000, outgoing only, ringing/active/terminated, audio bound to one call')
