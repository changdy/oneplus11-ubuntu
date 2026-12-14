import os
import time
import uuid

import gi
gi.require_version('Gst', '1.0')
gi.require_version('GstApp', '1.0')
gi.require_version('GstVideo', '1.0')
from gi.repository import Gio, GLib, Gst, GstApp, GstVideo

from verify_phosh_snapshot import (activate, camera_permission_button, libcamera_sources,
                                   pipewire_objects, portal_camera_present, wait_for)


PORTAL = 'org.freedesktop.portal.Desktop'
DESKTOP = '/org/freedesktop/portal/desktop'
CAMERA = 'org.freedesktop.portal.Camera'
REQUEST = 'org.freedesktop.portal.Request'
REGISTRY = 'org.freedesktop.host.portal.Registry'
APP_ID = 'org.example.SalamiCameraProbe'


def portal_open(bus):
    bus.call_sync(PORTAL, DESKTOP, REGISTRY, 'Register', GLib.Variant('(sa{sv})', (APP_ID, {})),
                  None, Gio.DBusCallFlags.NONE, 20_000, None)
    print(f'Camera portal fixture HostRegistry registered {APP_ID}', flush=True)
    token = f'camera_{uuid.uuid4().hex}'
    peer = bus.get_unique_name()[1:].replace('.', '_')
    path = f'{DESKTOP}/request/{peer}/{token}'
    responses = []

    def response(_connection, _sender, _path, _interface, _signal, parameters, _data=None):
        responses.append(parameters.unpack()[0])

    subscription = bus.signal_subscribe(PORTAL, REQUEST, 'Response', path, None,
                                        Gio.DBusSignalFlags.NONE, response)
    accepted = False
    answered = False
    try:
        (request,) = bus.call_sync(PORTAL, DESKTOP, CAMERA, 'AccessCamera',
                                   GLib.Variant('(a{sv})', ({'handle_token': GLib.Variant('s', token)},)),
                                   GLib.VariantType.new('(o)'), Gio.DBusCallFlags.NONE, 20_000, None).unpack()
        assert request == path, request
        print('Camera portal fixture AccessCamera created a request', flush=True)
        context = GLib.MainContext.default()
        deadline = time.monotonic() + 42
        while not responses and time.monotonic() < deadline:
            while context.pending():
                context.iteration(False)
            if not answered and not responses:
                action = camera_permission_button()
                if action:
                    activate(action)
                    answered = True
                    print('Camera portal fixture granted access in the Phosh camera prompt', flush=True)
            time.sleep(0.3)
        assert responses == [0], f'Unexpected portal response {responses}'
        accepted = True
        print('Camera portal fixture AccessCamera response = 0', flush=True)
    finally:
        bus.signal_unsubscribe(subscription)
        if not accepted and not responses:
            try:
                bus.call_sync(PORTAL, path, REQUEST, 'Close', None, None,
                              Gio.DBusCallFlags.NONE, 4_000, None)
            except GLib.Error:
                pass  # The timeout may have expired after the portal closed the request.

    result, descriptors = bus.call_with_unix_fd_list_sync(
        PORTAL, DESKTOP, CAMERA, 'OpenPipeWireRemote', GLib.Variant('(a{sv})', ({},)),
        GLib.VariantType.new('(h)'), Gio.DBusCallFlags.NONE, 20_000, None, None)
    assert descriptors.get_length() == 1
    descriptor = descriptors.get(result.get_child_value(0).get_handle())
    print('Camera portal fixture OpenPipeWireRemote returned a descriptor', flush=True)
    return descriptor


def capture_frames(descriptor, expected_serial):
    provider = Gst.DeviceProviderFactory.get_by_name('pipewiredeviceprovider')
    assert provider is not None
    provider.set_property('fd', descriptor)
    assert provider.start(), 'Could not start the provider on the portal remote'
    try:
        devices = [device for device in provider.get_devices() if device.has_classes('Video/Source')]
        cameras = {str(device.get_property('serial')): device for device in devices}
        assert expected_serial in cameras, {
            serial: device.get_display_name() for serial, device in cameras.items()}
        camera_device = cameras[expected_serial]
        print(f'Camera portal fixture remote listed VIMC source {camera_device.get_display_name()} '
              f'(serial {expected_serial})', flush=True)
        source = camera_device.create_element('portal-camera')
        assert source.get_property('fd') == descriptor
        source.set_property('num-buffers', 3)
        pipeline = Gst.Pipeline.new('verify-camera-remote')
        capture = Gst.parse_bin_from_description(
            'capsfilter caps=video/x-raw,width=640,height=480 ! videoconvert ! video/x-raw,format=RGB '
            '! appsink name=sink sync=false max-buffers=3', True)
        pipeline.add(source)
        pipeline.add(capture)
        assert source.link(capture)
        sink = capture.get_by_name('sink')
        assert isinstance(sink, GstApp.AppSink)
        assert pipeline.set_state(Gst.State.PLAYING) != Gst.StateChangeReturn.FAILURE
        try:
            timestamps = []
            for index in range(3):
                sample = sink.try_pull_sample(25 * Gst.SECOND)
                if sample is None:
                    error = pipeline.get_bus().pop_filtered(Gst.MessageType.ERROR)
                    raise AssertionError(error.parse_error() if error else f'No buffer {index + 1}')
                info = GstVideo.VideoInfo.new_from_caps(sample.get_caps())
                assert (info.width, info.height) == (640, 480)
                buffer = sample.get_buffer()
                assert buffer.get_size() >= 640 * 480 * 3
                line = buffer.extract_dup(info.offset[0] + 240 * info.stride[0], 640 * 3)
                colors = {tuple(component // 64 for component in line[x * 3:x * 3 + 3])
                          for x in range(20, 630, 30)}
                assert len(colors) >= 3, colors
                timestamps.append(buffer.pts)
                print(f'Camera portal fixture frame {index + 1}: RGB 640x480, {len(colors)} color groups',
                      flush=True)
            assert Gst.CLOCK_TIME_NONE not in timestamps and timestamps[0] < timestamps[1] < timestamps[2], timestamps
        finally:
            pipeline.set_state(Gst.State.NULL)
    finally:
        provider.stop()


def main():
    wait_for('the camera portal recognizing the VIMC source', portal_camera_present, 25)
    print('Camera portal fixture IsCameraPresent = true', flush=True)
    sources = wait_for('the VIMC camera in the PipeWire graph', lambda: libcamera_sources(pipewire_objects()), 30)
    assert len(sources) == 1, sources
    expected_serial = str(next(iter(sources.values()))['object.serial'])
    bus = Gio.DBusConnection.new_for_address_sync(
        os.environ['DBUS_SESSION_BUS_ADDRESS'],
        Gio.DBusConnectionFlags.AUTHENTICATION_CLIENT | Gio.DBusConnectionFlags.MESSAGE_BUS_CONNECTION,
        None, None)
    try:
        descriptor = portal_open(bus)
        try:
            Gst.init(None)
            capture_frames(descriptor, expected_serial)
        finally:
            os.close(descriptor)
    finally:
        bus.close_sync(None)
    print('SALAMI_PHOSH_CAMERA_PORTAL_UI_PASS', flush=True)


if __name__ == '__main__':
    main()
