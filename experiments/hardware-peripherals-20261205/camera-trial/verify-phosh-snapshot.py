from collections import Counter
import json
import os
from pathlib import Path
import subprocess
import time

import gi
gi.require_version('GdkPixbuf', '2.0')
from gi.repository import GdkPixbuf, GLib
import pyatspi


RUNTIME = Path(os.environ['XDG_RUNTIME_DIR'])
PICTURES = Path.home() / 'Pictures'
PREVIEW = RUNTIME / 'snapshot-preview.png'
APP_LOG = RUNTIME / 'snapshot.log'
PORTAL_LOG = RUNTIME / 'snapshot-portal.log'


def wait_for(description, probe, seconds=35):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        value = probe()
        if value:
            return value
        time.sleep(0.3)
    raise AssertionError(f'Did not observe {description}')


def pipewire_objects():
    try:
        return json.loads(subprocess.check_output(['pw-dump'], text=True, timeout=22))
    except subprocess.TimeoutExpired:
        return []


def portal_camera_present():
    response = subprocess.check_output([
        'gdbus', 'call', '--session', '--timeout', '8', '--dest', 'org.freedesktop.portal.Desktop',
        '--object-path', '/org/freedesktop/portal/desktop', '--method',
        'org.freedesktop.DBus.Properties.Get', 'org.freedesktop.portal.Camera', 'IsCameraPresent',
    ], text=True, timeout=10)
    return '<true>' in response


def props(item):
    return item.get('info', {}).get('props', {})


def libcamera_sources(objects):
    return {item['id']: props(item) for item in objects
            if props(item).get('media.class') == 'Video/Source'
            and props(item).get('device.api') == 'libcamera'}


def snapshot_link():
    objects = pipewire_objects()
    sources = libcamera_sources(objects)
    for link in objects:
        if link['type'] != 'PipeWire:Interface:Link':
            continue
        info = link.get('info', {})
        source = sources.get(info.get('output-node-id'))
        if source and info.get('state') == 'active':
            return source.get('node.description') or source['node.name'], info['input-node-id']
    return None


def button(label, application=None, visible_text=None):
    desktop = pyatspi.Registry.getDesktop(0)
    for root in desktop:
        if application and application not in (root.name or '').casefold():
            continue
        stack = [root]
        context_visible = visible_text is None
        result = None
        while stack:
            node = stack.pop()
            if node is None:
                continue
            # Accessible wrappers for nodes removed during startup can report -1 children.
            stack.extend(child for child in node)
            state = node.getState()
            if not state.contains(pyatspi.STATE_SHOWING):
                continue
            labels = ((node.name or '').casefold(), (node.description or '').casefold())
            if visible_text and any(visible_text in text for text in labels):
                context_visible = True
            if context_visible and result:
                return result
            if label not in labels or not state.contains(pyatspi.STATE_SENSITIVE):
                continue
            try:
                action = node.queryAction()
            except NotImplementedError:
                continue
            for index in range(action.nActions):
                if action.getName(index).casefold() in ('click', 'press', 'activate'):
                    result = action, index
                    if context_visible:
                        return result
                    break
    return None


def activate(action):
    interface, index = action
    assert interface.doAction(index)


def camera_permission_button():
    return button('ok', 'phosh', 'the camera') or button('allow', 'phosh', 'the camera')


def color_bands(image):
    width, height = image.get_width(), image.get_height()
    pixels = image.get_pixels()
    stride, channels = image.get_rowstride(), image.get_n_channels()
    counts = Counter()
    for y in range(height * 3 // 10, height * 7 // 10, max(1, height // 50)):
        for x in range(width // 7, width * 6 // 7, max(1, width // 60)):
            offset = y * stride + x * channels
            rgb = pixels[offset:offset + 3]
            if max(rgb) - min(rgb) >= 65:
                counts[tuple(component // 64 for component in rgb)] += 1
    return sum(count >= 20 for count in counts.values())


def preview_frame():
    subprocess.run(['grim', '-o', 'HEADLESS-1', str(PREVIEW)], check=True, timeout=10)
    image = GdkPixbuf.Pixbuf.new_from_file(str(PREVIEW))
    bands = color_bands(image)
    if bands >= 3:
        return image.get_width(), image.get_height(), bands
    return None


def photos():
    return {path for path in PICTURES.rglob('*') if path.suffix.lower() in ('.jpeg', '.jpg', '.png')}


def saved_photo(existing):
    for path in sorted(photos() - existing):
        try:
            image = GdkPixbuf.Pixbuf.new_from_file(str(path))
        except GLib.Error:
            continue  # Snapshot can create the file before the encoder finishes it.
        bands = color_bands(image)
        if min(image.get_width(), image.get_height()) >= 240 and bands >= 3:
            return path, image.get_width(), image.get_height(), bands
    return None


def verify(snapshot):
    permission_answered = False

    def ensure_running():
        if snapshot.poll() is not None:
            raise RuntimeError(f'Snapshot exited with status {snapshot.returncode}')

    def access_requested():
        ensure_running()
        return 'member=AccessCamera' in PORTAL_LOG.read_text()

    window = 'app_id:org.gnome.Snapshot'
    subprocess.run(['wlrctl', 'toplevel', 'waitfor', window], check=True, timeout=210)
    print('Snapshot fixture registered its Wayland window', flush=True)
    subprocess.run(['wlrctl', 'toplevel', 'focus', window], check=True, timeout=15)
    subprocess.run(['wlrctl', 'toplevel', 'waitfor', window, 'state:active'], check=True, timeout=18)
    print('Snapshot fixture Phoc focused the camera window', flush=True)
    # Make keyboard focus reach GTK even when the headless seat has no attached inputs.
    subprocess.run(['wlrctl', 'keyboard', 'type', 'x'], check=True, timeout=15)
    wait_for('Snapshot requesting access from the camera portal', access_requested, 65)
    print('Snapshot fixture observed Camera.AccessCamera from the app', flush=True)

    def has_camera_descriptor():
        nonlocal permission_answered
        ensure_running()
        if 'Starting device provider with file descriptor:' in APP_LOG.read_text():
            return True
        permission = None if permission_answered else camera_permission_button()
        if permission:
            activate(permission)
            permission_answered = True
            print('Snapshot fixture answered the Phosh camera permission prompt', flush=True)
        return False

    wait_for('Snapshot receiving the camera portal descriptor', has_camera_descriptor, 50)
    assert 'member=OpenPipeWireRemote' in PORTAL_LOG.read_text()
    print('Snapshot fixture obtained the Camera portal PipeWire descriptor', flush=True)
    source, consumer = wait_for('a libcamera link to the Snapshot viewfinder', snapshot_link, 45)
    print(f'Snapshot fixture active PipeWire link from {source} to node {consumer}', flush=True)
    width, height, bands = wait_for('colored VIMC preview on the compositor', preview_frame, 45)
    print(f'Snapshot fixture visible preview on {width}x{height} output with {bands} color groups', flush=True)

    existing = photos()
    shutter = button('take picture') or button('take photo')
    if shutter:
        activate(shutter)
        print('Snapshot fixture activated the camera shutter button', flush=True)
    else:
        subprocess.run(['wlrctl', 'keyboard', 'type', 't'], check=True, timeout=8)
        print('Snapshot fixture pressed the Snapshot shutter shortcut', flush=True)
    image, width, height, bands = wait_for('a decoded color photograph', lambda: saved_photo(existing), 25)
    print(f'Snapshot fixture saved {image.suffix} at {width}x{height} with {bands} color groups', flush=True)
    print('SALAMI_PHOSH_SNAPSHOT_UI_PASS', flush=True)


def main():
    sources = wait_for('the WirePlumber libcamera source', lambda: libcamera_sources(pipewire_objects()))
    print(f'Snapshot fixture WirePlumber exposed {len(sources)} libcamera source(s)', flush=True)
    wait_for('the camera portal recognizing the libcamera source', portal_camera_present, 20)
    print('Snapshot fixture Camera.IsCameraPresent is true before app launch', flush=True)
    with PORTAL_LOG.open('wb') as portal, APP_LOG.open('wb') as app:
        monitor = subprocess.Popen(['dbus-monitor', '--session',
                                    "type='method_call',interface='org.freedesktop.host.portal.Registry'",
                                    "type='method_call',interface='org.freedesktop.portal.Camera'"],
                                   stdout=portal, stderr=subprocess.STDOUT)
        try:
            time.sleep(0.5)
            snapshot = subprocess.Popen(['snapshot', '--debug'], stdout=app, stderr=subprocess.STDOUT,
                                        env=dict(os.environ, GSK_RENDERER='cairo', GST_DEBUG='GST_REGISTRY:3'))
            try:
                verify(snapshot)
            except BaseException:
                for process_file in ('wchan', 'status', f'task/{snapshot.pid}/children'):
                    try:
                        data = (Path('/proc') / str(snapshot.pid) / process_file).read_text().splitlines()
                    except (OSError, UnicodeDecodeError):
                        continue
                    print(f'Snapshot fixture process {process_file}: {data[:12]}', flush=True)
                raise
            finally:
                if snapshot.poll() is None:
                    snapshot.terminate()
                snapshot.wait(timeout=8)
        finally:
            monitor.terminate()
            monitor.wait(timeout=8)


if __name__ == '__main__':
    try:
        main()
    except BaseException:
        for log in (APP_LOG, PORTAL_LOG):
            if log.is_file():
                lines = log.read_text(errors='replace').splitlines()
                details = ('Camera found:', 'Device provider', 'Installing camera', 'camerabin state', 'ERROR')
                for line in lines[:-45]:
                    if any(marker in line for marker in details):
                        print(line, flush=True)
                print('\n'.join(lines[-45:]), flush=True)
        subprocess.run(['journalctl', '--user', '-n', '30', '--no-pager',
                        '-u', 'wireplumber.service', '-u', 'xdg-desktop-portal.service'], check=False)
        raise
