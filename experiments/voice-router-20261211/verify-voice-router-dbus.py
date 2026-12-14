"""Model the standalone call objects exported by Ubuntu ModemManager on a private bus."""
from contextlib import redirect_stdout
import importlib.util
from io import StringIO
import os
from pathlib import Path
import sys
import tempfile
import threading
import time
from unittest.mock import patch

from gi.repository import Gio, GLib

file, expected = sys.argv[1:]
spec = importlib.util.spec_from_file_location('call_observer', file)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
MM = module.MM
ROOT = module.ROOT
VOICE = MM + '.Modem.Voice'
CALL = MM + '.Call'
PROPS = 'org.freedesktop.DBus.Properties'
MODEM = ROOT + '/Modem/0'
PATHS = [ROOT + '/Call/' + str(i) for i in (2, 5, 7)]
fields = ('Number', 'Direction', 'State', 'StateReason')
signatures = dict(zip(fields, ('s', 'u', 'u', 'u')))
props = {p: dict(zip(fields, ('', 0, 0, 0))) for p in PATHS}
listed = []
number = '13000000000'
other = '13000000001'
ready = threading.Event()
interface = Gio.DBusNodeInfo.new_for_xml(f"""<node>
<interface name="{module.OBJECTS}"><method name="GetManagedObjects"><arg type="a{{oa{{sa{{sv}}}}}}" direction="out"/></method></interface>
<interface name="{VOICE}"><property name="Calls" type="ao" access="read"/><signal name="CallAdded"><arg type="o"/></signal><signal name="CallDeleted"><arg type="o"/></signal></interface>
<interface name="{CALL}"><property name="Number" type="s" access="read"/><property name="Direction" type="u" access="read"/><property name="State" type="u" access="read"/><property name="StateReason" type="u" access="read"/><signal name="StateChanged"><arg type="u"/><arg type="u"/><arg type="u"/></signal></interface>
</node>""")
address = os.environ['DBUS_SESSION_BUS_ADDRESS']
assert address.startswith('unix:') and not os.environ.get('DBUS_SYSTEM_BUS_ADDRESS')
shared = {}

def serve():
    context = GLib.MainContext.new()
    context.push_thread_default()
    bus = Gio.DBusConnection.new_for_address_sync(address, Gio.DBusConnectionFlags.AUTHENTICATION_CLIENT |
                                                  Gio.DBusConnectionFlags.MESSAGE_BUS_CONNECTION)
    loop = GLib.MainLoop.new(context, False)
    def managed(connection, sender, path, iface, method, params, inv):
        # ObjectManager lists only the modem. Each call is exported independently.
        objects = {MODEM: {VOICE: {'Calls': GLib.Variant('ao', list(listed))}}}
        inv.return_value(GLib.Variant('(a{oa{sa{sv}}})', (objects,)))
    def prop(connection, sender, path, iface, name):
        if iface == VOICE:
            return GLib.Variant('ao', list(listed))
        return GLib.Variant(signatures[name], props[path][name])
    bus.register_object(ROOT, interface.lookup_interface(module.OBJECTS), managed, None, None)
    bus.register_object(MODEM, interface.lookup_interface(VOICE), None, prop, None)
    for path in PATHS:
        bus.register_object(path, interface.lookup_interface(CALL), None, prop, None)
    result = bus.call_sync('org.freedesktop.DBus', '/org/freedesktop/DBus', 'org.freedesktop.DBus',
                           'RequestName', GLib.Variant('(su)', (MM, 4)), None, 0, 2500)
    assert result.unpack() == (1,)
    shared.update(bus=bus, loop=loop)
    ready.set()
    loop.run()
    context.pop_thread_default()

thread = threading.Thread(target=serve, daemon=True)
thread.start()
assert ready.wait(8), 'Private ModemManager test service did not initialize'
server = shared['bus']
owner = server.get_unique_name()
client = Gio.bus_get_sync(Gio.BusType.SESSION)
context = GLib.MainContext.default()

def pump():
    until = time.monotonic() + .12
    while time.monotonic() < until:
        while context.pending():
            context.iteration(False)
        time.sleep(.002)

def emit(path, iface, member, signature, arguments):
    server.emit_signal(None, path, iface, member, GLib.Variant(signature, arguments))
    server.flush_sync()
    pump()

def add(path, phone, direction, state=0):
    props[path].update(Number=phone, Direction=direction, State=state, StateReason=0)
    listed.append(path)
    emit(MODEM, VOICE, 'CallAdded', '(o)', (path,))

def change(path, state):
    old = props[path]['State']
    props[path].update(State=state, StateReason=1)
    emit(path, CALL, 'StateChanged', '(uuu)', (old, state, 1))

def remove(path):
    listed.remove(path)
    emit(MODEM, VOICE, 'CallDeleted', '(o)', (path,))

capture = StringIO()
with redirect_stdout(capture), patch.object(module.subprocess, 'Popen') as launch:
    launch.return_value.poll.return_value = None
    obs = module.Observer(client, all_calls=True)
    obs.start()
    incoming, outgoing, delayed = PATHS

    add(incoming, number, 1, 3)
    assert not launch.called
    change(incoming, 4)
    launch.assert_called_once_with(['/usr/lib/salami/voice-audio', '--active-call', incoming, '--until-hangup'])
    change(incoming, 4)
    emit(incoming, PROPS, 'PropertiesChanged', '(sa{sv}as)', (CALL, {'State': GLib.Variant('u', 4)}, []))
    assert launch.call_count == 1
    add(outgoing, other, 2, 2)
    assert obs.selected == (owner, incoming) and launch.call_count == 1
    change(incoming, 5)
    assert obs.selected is None and launch.return_value.terminate.call_count == 1
    change(outgoing, 4)
    assert obs.selected == (owner, outgoing) and launch.call_count == 2
    change(incoming, 4)
    assert obs.selected is None and launch.return_value.terminate.call_count == 2
    change(incoming, 5)
    assert obs.selected == (owner, outgoing) and launch.call_count == 3
    remove(outgoing)
    assert obs.selected is None and launch.return_value.terminate.call_count == 3
    change(incoming, 7)
    assert obs.selected is None

    props[delayed].update(State=4, Direction=1)
    emit(MODEM, VOICE, 'CallAdded', '(o)', (delayed,))
    assert obs.selected is None
    listed.append(delayed)
    emit(MODEM, PROPS, 'PropertiesChanged', '(sa{sv}as)', (VOICE, {'Calls': GLib.Variant('ao', listed)}, []))
    assert obs.selected == (owner, delayed) and launch.call_count == 4
    obs.close()
    assert launch.return_value.terminate.call_count == 4

    obs = module.Observer(client, all_calls=True)
    obs.start()
    assert obs.selected == (owner, delayed) and launch.call_count == 5
    server.call_sync('org.freedesktop.DBus', '/org/freedesktop/DBus', 'org.freedesktop.DBus',
                     'ReleaseName', GLib.Variant('(s)', (MM,)), None, 0, 2000)
    pump()
    assert obs.selected is None and launch.return_value.terminate.call_count == 5
    server.call_sync('org.freedesktop.DBus', '/org/freedesktop/DBus', 'org.freedesktop.DBus',
                     'RequestName', GLib.Variant('(su)', (MM, 4)), None, 0, 2000)
    pump()
    assert obs.selected == (owner, delayed) and launch.call_count == 6
    obs.close()
    assert launch.return_value.terminate.call_count == 6
    assert launch.return_value.wait.call_count == 6
assert number not in capture.getvalue() and other not in capture.getvalue()
print('PASS: incoming and outgoing ACTIVE only, held/resume, two ACTIVE calls, late Calls, no duplicate starts, passive startup, owner loss/return, close reaps child')

# Invoke the actual main entry on a private bus and stop it with SIGTERM.
import subprocess
if os.environ.get('FIXTURE_TEST_PROCESS'):
  with tempfile.TemporaryDirectory() as tmp:
    marker = Path(tmp) / 'marker'
    audio = Path(tmp) / 'voice-audio'
    wrapper = Path(tmp) / 'run-monitor.py'
    log = Path(tmp) / 'monitor.log'
    audio.write_text(r"""#!/bin/sh
trap 'printf "restore\n" >> "$FIXTURE_MARKER"; exit 0' TERM
printf "start %s\n" "$*" >> "$FIXTURE_MARKER"
while :; do sleep .05; done
""")
    audio.chmod(0o755)
    wrapper.write_text(
        'from functools import partial\n'
        'import runpy\n'
        f'module = runpy.run_path({str(Path(file).resolve())!r})\n'
        f'module["main"].__globals__["Observer"] = partial(module["Observer"], audio={str(audio)!r})\n'
        'module["main"]()\n'
    )
    command = [
        'qemu-aarch64-static', '-L', os.environ['FIXTURE_ARM_ROOT'], '-E',
        f'PYTHONHOME={os.environ["FIXTURE_ARM_ROOT"]}/usr',
        f'{os.environ["FIXTURE_ARM_ROOT"]}/usr/bin/python3', '-B', str(wrapper), '--all-calls',
    ]
    env = dict(os.environ, FIXTURE_MARKER=str(marker), DBUS_SYSTEM_BUS_ADDRESS=address)
    with log.open('w') as output:
        monitor = subprocess.Popen(command, env=env, stdout=output, stderr=subprocess.STDOUT)
        try:
            deadline = time.monotonic() + 20
            while monitor.poll() is None and not marker.exists() and time.monotonic() < deadline:
                time.sleep(.02)
            assert marker.is_file(), log.read_text()
            monitor.terminate()
            assert monitor.wait(8) == 0, log.read_text()
            assert marker.read_text().splitlines() == [f'start --active-call {delayed} --until-hangup', 'restore']
        finally:
            if monitor.poll() is None:
                monitor.kill()
                monitor.wait()
  print('PASS: SIGTERM to actual ARM64 monitor reaches helper, waits for restore, and exits')
shared['loop'].quit()
thread.join(3)
assert not thread.is_alive()
