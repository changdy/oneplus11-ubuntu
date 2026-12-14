from pathlib import Path
import re
import shutil
import subprocess
import sys


system, target, ssc = map(Path, sys.argv[1:])
triplet = 'aarch64-linux-gnu'
library_dir = Path('usr/lib') / triplet
loader = 'ld-linux-aarch64.so.1'
dirs = (system / library_dir, system / library_dir / 'systemd', ssc / library_dir)
queue = []


def copy(source, relative, elf=False):
    destination = target / relative
    destination.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(source, destination)
    if elf:
        queue.append(destination)


for program in ('usr/bin/dbus-daemon', 'usr/bin/udevadm', 'usr/bin/python3', 'usr/bin/qrtr-lookup',
                'usr/lib/systemd/systemd-udevd'):
    copy(system / program, program, elf=True)
copy(system / library_dir / loader, f'lib/{loader}')
copy(system / library_dir / 'libqrtr.so.1', library_dir / 'libqrtr.so.1', elf=True)

for relative in ('usr/lib/python3.14', 'usr/lib/python3/dist-packages/dbus',
                 'usr/lib/python3/dist-packages/gi', str(library_dir / 'girepository-1.0')):
    shutil.copytree(system / relative, target / relative,
                    ignore=shutil.ignore_patterns('__pycache__', '*.pyc', 'sitecustomize.py'), dirs_exist_ok=True)
    queue.extend((target / relative).rglob('*.so'))
for module in (system / 'usr/lib/python3/dist-packages').glob('_dbus*.so'):
    copy(module, Path('usr/lib/python3/dist-packages') / module.name, elf=True)

queue.append(target / 'usr/libexec/iio-sensor-proxy')
if (target / 'usr/bin/ssccli').is_file():
    queue.append(target / 'usr/bin/ssccli')
while queue:
    binary = queue.pop()
    metadata = subprocess.check_output(['readelf', '-d', str(binary)], text=True)
    for needed in re.findall(r'Shared library: \[([^]]+)\]', metadata):
        relative = library_dir / needed
        if (target / relative).exists():
            continue
        source = next((directory / needed for directory in dirs if (directory / needed).exists()), None)
        if source is None:
            raise FileNotFoundError(f'{binary} requires {needed}')
        copy(source, relative, elf=True)
