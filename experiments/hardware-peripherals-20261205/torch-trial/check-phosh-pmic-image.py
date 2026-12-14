#!/usr/bin/env python3
import re
import struct
import subprocess
import sys
from pathlib import Path

build = Path(sys.argv[1])
kernel = build / 'work/kernel-build'
dtb = (kernel / 'arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dtb').read_bytes()
with (build / 'artifacts/boot-phosh-usb.img').open('rb') as image:
    header = image.read(4096)
    assert header.startswith(b'ANDROID!'), 'Android boot header missing'
    size, = struct.unpack_from('<I', header, 8)
    assert size > len(dtb), 'Android boot kernel is shorter than the DTB'
    image.seek(4096 + size - len(dtb))
    packaged_dtb = image.read(len(dtb))
assert packaged_dtb == dtb, 'Packaged DTB differs from the separately built DTB'
tree = subprocess.run([kernel / 'scripts/dtc/dtc', '-q', '-I', 'dtb', '-O', 'dts'],
                      input=packaged_dtb, stdout=subprocess.PIPE, check=True).stdout.decode()
led, = re.findall(r'led-controller@ee00\s*\{[^{}]*\bled-0\s*\{([^{}]*)\}', tree)
assert re.search(r'\bfunction\s*=\s*"flash";', led)
assert re.search(r'\bcolor\s*=\s*<0x00>;', led)
assert re.search(r'\bled-sources\s*=\s*<0x01\s+0x02>;', led)
assert 'function-enumerator' not in led, 'Packaged torch would be named white:flash-0'
print('Packaged Salami DTB: white:flash, PM8550 channels 1 and 2')
