"""Read allowlisted PHB110 boot identity fields from the running kernel."""

from pathlib import Path
import gzip
import os
import re


DT = Path('/sys/firmware/devicetree/base')
KEYS = {
    'slot_suffix': r'(?:_[ab]|[ab])',
    'flash.locked': r'[01]',
    'vbmeta.device_state': r'(?:locked|unlocked)',
    'verifiedbootstate': r'(?:green|yellow|orange|red)',
}


def read(path):
    try:
        return path.read_bytes().decode('ascii', 'replace').strip('\0\n ')
    except (FileNotFoundError, PermissionError):
        return None


print('kernel', os.uname().release)
for item in (DT / 'model', Path('/etc/salami-phosh-release')):
    value = read(item)
    if value is not None and re.fullmatch(r'[ -~]{1,120}', value):
        print(item.name, value)

for item in (Path('/proc/cmdline'), Path('/proc/bootconfig'), DT / 'chosen/bootargs', DT / 'chosen/bootconfig'):
    value = read(item)
    if value is None:
        print(f'{item}: unavailable')
        continue
    found = False
    for key, expected in KEYS.items():
        pattern = rf'(?:^|\s)androidboot\.{re.escape(key)}\s*=\s*"?({expected})"?(?=\s|$)'
        for field in re.findall(pattern, value):
            print(f'{item}: {key}={field}')
            found = True
    if not found:
        print(f'{item}: no allowlisted boot identity fields')

for item, name in ((DT / 'firmware/android/slot_suffix', 'slot_suffix'),
                   (DT / 'firmware/android/vbmeta/device_state', 'vbmeta.device_state'),
                   (DT / 'firmware/android/verifiedbootstate', 'verifiedbootstate')):
    value = read(item)
    print(f'{item}: {value if value is not None and re.fullmatch(KEYS[name], value) else "unavailable"}')

runtime_config = Path('/proc/config.gz')
if runtime_config.is_file():
    with gzip.open(runtime_config, 'rt', encoding='ascii') as content:
        config = content.read()
    print('runtime kernel boot config support', 'enabled' if 'CONFIG_BOOT_CONFIG=y\n' in config else 'disabled')
else:
    config = read(Path('/boot') / ('config-' + os.uname().release))
    if config is not None:
        print('installed kernel boot config support', 'enabled' if 'CONFIG_BOOT_CONFIG=y\n' in config else 'disabled')
