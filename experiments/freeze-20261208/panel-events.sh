python3 -u - <<'PY' &
import os, pathlib, re, select, struct, time

inputs = {}
for path in pathlib.Path('/sys/class/input').glob('event*'):
    name = (path/'device/name').read_text().strip()
    if re.search(r'pmic.*pwr|gpio.keys|syna|s3908|tcm', name, re.I):
        fd = os.open('/dev/input/' + path.name, os.O_RDONLY | os.O_NONBLOCK)
        inputs[fd] = name
        print('PANEL_INPUT_DEVICE', path.name, name)
event = struct.Struct('@llHHI')
deadline = time.monotonic() + 115
frames = {fd: 0 for fd in inputs}
while inputs and time.monotonic() < deadline:
    for fd in select.select(list(inputs), [], [], 1)[0]:
        data = os.read(fd, event.size * 128)
        if not data:
            os.close(fd)
            del inputs[fd]
            continue
        for ts, sub, kind, code, value in event.iter_unpack(data):
            if kind == 1 and code in (116, 143):
                print('PANEL_INPUT_POWER', inputs[fd], code, value,
                      'uptime', round(time.clock_gettime(time.CLOCK_BOOTTIME), 2))
            if kind == 0 and code == 0 and re.search(r'syna|s3908|tcm', inputs[fd], re.I):
                frames[fd] += 1
                if frames[fd] == 1 or frames[fd] % 20 == 0:
                    print('PANEL_INPUT_TOUCH_FRAMES', frames[fd], 'uptime',
                          round(time.clock_gettime(time.CLOCK_BOOTTIME), 2))
for fd in inputs:
    os.close(fd)
PY
