import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import time

import dbus
import dbus.mainloop.glib
from gi.repository import GLib


SERVICE = 'net.hadess.SensorProxy'
SENSOR_PATH = '/net/hadess/SensorProxy'
SYSFS_DEVICE = '/sys/devices/virtual/misc/fastrpc-adsp'
FIXTURE = Path('/fixture')
MODE = (FIXTURE / 'test-mode').read_text().strip()
DATA = Path('/usr/lib/python3/dist-packages/ssc_server/data')
logs = []
processes = []


def spawn(program, name, env=None):
    path = Path('/run') / f'{name}.log'
    logs.append(path)
    with path.open('wb') as output:
        process = subprocess.Popen(program, stdout=output, stderr=subprocess.STDOUT,
                                   start_new_session=True, env=env)
    processes.append(process)
    return process


def stop(process):
    if process.poll() is None:
        os.killpg(process.pid, signal.SIGTERM)
        try:
            process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            os.killpg(process.pid, signal.SIGKILL)
            process.wait(timeout=5)


def eventually(description, predicate, seconds=25, process=None):
    deadline = time.monotonic() + seconds
    context = GLib.MainContext.default()
    while time.monotonic() < deadline:
        if process is not None and process.poll() is not None:
            raise RuntimeError(f'Process exited ({process.returncode}) while waiting for {description}')
        while context.pending():
            context.iteration(False)
        if predicate():
            return
        time.sleep(0.1)
    raise AssertionError(f'Did not observe {description}')


def device_tags():
    data = subprocess.check_output(['udevadm', 'info', '--query=property', SYSFS_DEVICE], text=True)
    return next(line.split('=', 1)[1].split() for line in data.splitlines()
                if line.startswith('IIO_SENSOR_PROXY_TYPE='))


def set_measurement(sensor, property_name, sample):
    path = DATA / f'sensor-{sensor}.json'
    data = json.loads(path.read_text())
    measurement = data['measurements'][0]
    measurement[property_name] = sample
    data['measurements'] = [measurement]
    temp = path.with_suffix('.new')
    temp.write_text(json.dumps(data))
    temp.replace(path)


def sensor_proxy(bus, tag):
    process = spawn(['/usr/libexec/iio-sensor-proxy'], tag, env=dict(os.environ, G_MESSAGES_DEBUG='all'))
    eventually(f'{tag} D-Bus owner', lambda: bus.name_has_owner(SERVICE), process=process)
    proxy = bus.get_object(SERVICE, SENSOR_PATH, introspect=False)
    return process, dbus.Interface(proxy, SERVICE), dbus.Interface(proxy, 'org.freedesktop.DBus.Properties')


def verify_pulse():
    env = dict(os.environ, PYTHONPATH='/usr/lib/python3/dist-packages/ssc_server')
    server = spawn([sys.executable, '/usr/libexec/installed-tests/libssc/ssc-server'],
                   'ssc-server', env=env)
    server_log = logs[-1]
    eventually('QRTR SSC simulator', lambda: 'Starting QRTR server (service 400)' in server_log.read_text(),
               seconds=80, process=server)
    set_measurement('accelerometer', 'acceleration', [0.0, -9.81, 0.0])
    set_measurement('light', 'intensity', [12.0, 24.0])
    led = Path('/run/ssc-fixture-brightness')
    fault_status = Path('/run/flash_fault')
    led.write_text('0\n')
    fault_status.write_text('\n')
    measurement = spawn(['/bin/sh', '/fixture/fixture-pulse.sh'], 'pulse-sampler')
    eventually('mock torch minimum', lambda: led.read_text().strip() == '1', process=measurement)
    set_measurement('light', 'intensity', [230.0, 460.0])
    inject_fault = MODE == 'pulse-fault'
    if inject_fault:
        fault_status.write_text('controller-over-temperature\n')
    eventually('mock torch off', lambda: led.read_text().strip() == '0', seconds=8)
    set_measurement('light', 'intensity', [12.0, 24.0])
    assert measurement.wait(timeout=12) == 0
    report = Path('/run/ssc-pulse/evidence.txt').read_text()
    print(report, end='')
    assert 'Y=-9.810000' in report, report
    assert Path('/run/ssc-pulse/client-starts').read_text().splitlines() == ['accelerometer', 'light']
    if inject_fault:
        assert '12.000000 Lux' in report and 'torch returned to off' in report
        assert 'torch-on reported flash fault: controller-over-temperature' in report
        assert 'torch contrast invalid due to flash fault status' in report
        assert 'torch-on recorded' not in report and '230.000000 Lux' not in report
        print('SALAMI_SSC_PULSE_FAULT_QEMU_PASS')
        return
    before = report.split('torch-off-before', 1)[1].split('torch set to minimum', 1)[0]
    pulse, after = report.split('torch-on', 1)[1].split('torch-off-after', 1)
    assert '12.000000 Lux' in before and '230.000000 Lux' in pulse and '12.000000 Lux' in after, report
    print('SALAMI_SSC_PULSE_QEMU_PASS')


def verify():
    if MODE in ('pulse', 'pulse-fault'):
        verify_pulse()
        return
    dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)
    bus = dbus.SystemBus()
    spawn([sys.executable, str(FIXTURE / 'fixture-polkit.py')], 'polkit')
    eventually('fixture policy service', lambda: bus.name_has_owner('org.freedesktop.PolicyKit1'))

    if MODE == 'candidate-empty':
        names = []

        def owner_changed(name, old_owner, new_owner):
            if new_owner:
                names.append(new_owner)

        receiver = bus.add_signal_receiver(owner_changed, signal_name='NameOwnerChanged',
                                           dbus_interface='org.freedesktop.DBus', arg0=SERVICE)
        empty = spawn(['/usr/libexec/iio-sensor-proxy'], 'proxy-empty')
        eventually('empty proxy to exit', lambda: empty.poll() is not None)
        assert empty.returncode == 0 and not bus.name_has_owner(SERVICE) and not names, names
        assert 'No sensors or missing kernel drivers' in logs[-1].read_text()
        receiver.remove()
        print('SALAMI_SSC_DESKTOP_EMPTY_PASS')
        return

    env = dict(os.environ, PYTHONPATH='/usr/lib/python3/dist-packages/ssc_server')
    server = spawn([sys.executable, '/usr/libexec/installed-tests/libssc/ssc-server'],
                   'ssc-server', env=env)
    server_log = logs[-1]
    eventually('QRTR service 400 mock', lambda: 'Starting QRTR server (service 400)' in server_log.read_text(),
               process=server)
    try:
        services = subprocess.check_output(['qrtr-lookup', '400'], text=True, timeout=3)
    except subprocess.TimeoutExpired as lookup:
        services = (lookup.output or b'').decode()
    print(f'SSC QRTR lookup output: {services.strip()}')
    assert any(line.split() and line.split()[0] == '400' for line in services.splitlines()), services
    tags = device_tags()
    assert 'ssc-light' in tags and 'ssc-accel' not in tags, tags
    print(f'SSC baseline udev tags: {tags}')

    if MODE == 'normal':
        baseline, _, props = sensor_proxy(bus, 'proxy-baseline')
        eventually('baseline ambient light declaration', lambda: props.Get(SERVICE, 'HasAmbientLight'), process=baseline)
        assert props.Get(SERVICE, 'HasAccelerometer') == False
        print('SSC baseline has light and lacks the accelerometer')
        stop(baseline)
        eventually('baseline D-Bus owner to exit', lambda: not bus.name_has_owner(SERVICE))

    rule = FIXTURE / '81-salami-ssc-accelerometer.rules'
    (Path('/etc/udev/rules.d') / rule.name).write_bytes(rule.read_bytes())
    subprocess.run(['udevadm', 'control', '--reload'], check=True)
    subprocess.run(['udevadm', 'trigger', '--action=add', SYSFS_DEVICE], check=True)
    subprocess.run(['udevadm', 'settle', '--timeout=15'], check=True)
    assert {'ssc-light', 'ssc-accel'} <= set(device_tags()), device_tags()

    set_measurement('accelerometer', 'acceleration', [0.0, -9.81, 0.0])
    set_measurement('light', 'intensity', [8.0, 16.0])
    activated = MODE == 'candidate-activated'
    if activated:
        assert not bus.name_has_owner(SERVICE)
        start = time.monotonic()
        bus.call_blocking(SERVICE, SENSOR_PATH, SERVICE, 'ClaimAccelerometer', '', (), timeout=40)
        print(f'SSC first Claim activated the service and returned after {time.monotonic() - start:.2f} seconds')
        sensor = bus.get_object(SERVICE, SENSOR_PATH, introspect=False)
        proxy = dbus.Interface(sensor, SERVICE)
        props = dbus.Interface(sensor, 'org.freedesktop.DBus.Properties')
        assert props.Get(SERVICE, 'AccelerometerOrientation') == 'normal'
        active = None
    else:
        active, proxy, props = sensor_proxy(bus, 'proxy-with-rule')
        active_log = logs[-1]

    def opened():
        return active_log.read_text().count("Attributes populated for 'rotv' sensor") >= 2

    if MODE == 'normal':
        eventually('light and accelerometer declaration',
                   lambda: props.Get(SERVICE, 'HasAmbientLight') and props.Get(SERVICE, 'HasAccelerometer'),
                   process=active)
        eventually('all candidate devices to be opened', opened, process=active)
    else:
        initial = (bool(props.Get(SERVICE, 'HasAccelerometer')), bool(props.Get(SERVICE, 'HasAmbientLight')))
        print(f'SSC initial state accelerometer={initial[0]} light={initial[1]}')
        if MODE == 'early-stock':
            assert initial == (False, False), initial
            proxy.ClaimAccelerometer(timeout=10)
            eventually('stock hardware discovery to finish', opened, process=active)
            assert props.Get(SERVICE, 'HasAccelerometer')
            proxy.ClaimAccelerometer(timeout=10)
            for _ in range(15):
                assert props.Get(SERVICE, 'AccelerometerOrientation') == 'undefined'
                time.sleep(0.1)
            proxy.ReleaseAccelerometer(timeout=10)
            proxy.ClaimAccelerometer(timeout=20)
            assert props.Get(SERVICE, 'AccelerometerOrientation') == 'normal'
            proxy.ReleaseAccelerometer(timeout=10)
            print('SALAMI_SSC_EARLY_STOCK_REPRODUCED')
            return
        assert initial == (True, True), initial

    changes = []

    def changed(interface, properties, invalidated):
        if interface == SERVICE:
            changes.extend(properties.items())

    receiver = bus.add_signal_receiver(changed, signal_name='PropertiesChanged',
                                       dbus_interface='org.freedesktop.DBus.Properties',
                                       bus_name=SERVICE, path=SENSOR_PATH)
    samples = [
        ('normal', [0.0, -9.81, 0.0], 8.0),
        ('left-up', [9.81, 0.0, 0.0], 240.0),
        ('bottom-up', [0.0, 9.81, 0.0], 8.0),
        ('right-up', [-9.81, 0.0, 0.0], 120.0),
    ]
    for index, (orientation, vector, lux) in enumerate(samples):
        changes.clear()
        set_measurement('accelerometer', 'acceleration', vector)
        set_measurement('light', 'intensity', [lux, lux * 2])
        if index == 0:
            if not activated:
                proxy.ClaimAccelerometer(timeout=20)
            proxy.ClaimLight(timeout=20)
            assert props.Get(SERVICE, 'LightLevelUnit') == 'lux'
        already_claimed = activated and index == 0
        eventually(f'{orientation} at {lux} lux',
                   lambda: props.Get(SERVICE, 'AccelerometerOrientation') == orientation and
                           float(props.Get(SERVICE, 'LightLevel')) == lux and
                           (already_claimed or ('AccelerometerOrientation', orientation) in changes) and
                           ('LightLevel', lux) in changes)
        print(f'SSC D-Bus sample orientation={orientation} lux={lux:g}')

    proxy.ReleaseLight(timeout=10)
    proxy.ReleaseAccelerometer(timeout=10)
    receiver.remove()
    if active is not None:
        stop(active)
    if activated:
        print('SALAMI_SSC_DESKTOP_ACTIVATION_PASS')
    print('SALAMI_SSC_DESKTOP_QEMU_PASS')


try:
    verify()
except BaseException:
    for path in logs:
        if path.is_file():
            print(f'Last lines of {path}:', file=sys.stderr)
            print('\n'.join(path.read_text(errors='replace').splitlines()[-56:]), file=sys.stderr)
    raise
finally:
    for process in reversed(processes):
        stop(process)
