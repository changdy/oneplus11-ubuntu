#!/usr/bin/env python3
import re
import struct
import subprocess
import sys
from pathlib import Path


def main():
    if len(sys.argv) not in (2, 3):
        raise SystemExit('Usage: verify-phosh-torch.py PHOSH_BUILD_DIRECTORY [BOOT_IMAGE]')
    build = Path(sys.argv[1])
    image_path = Path(sys.argv[2]) if len(sys.argv) == 3 else build / 'artifacts/boot-phosh-usb.img'
    kernel = build / 'work/kernel-build'
    dtb = (kernel / 'arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dtb').read_bytes()
    with image_path.open('rb') as image:
        # The Android v4 boot kernel starts after the first 4 KiB page.
        header = image.read(4096)
        if len(header) != 4096 or not header.startswith(b'ANDROID!'):
            raise SystemExit('Missing Android boot image header')
        if struct.unpack_from('<I', header, 40)[0] != 4:
            raise SystemExit('The Salami torch check expects an Android v4 boot image')
        kernel_size, = struct.unpack_from('<I', header, 8)
        if kernel_size <= len(dtb):
            raise SystemExit('Android boot kernel is shorter than the appended Salami DTB')
        image.seek(4096 + kernel_size - len(dtb))
        packaged_dtb = image.read(len(dtb))
    if packaged_dtb != dtb:
        raise SystemExit('Packaged Salami DTB differs from the built DTB')

    tree = subprocess.run(
        [kernel / 'scripts/dtc/dtc', '-q', '-I', 'dtb', '-O', 'dts'],
        input=packaged_dtb, stdout=subprocess.PIPE, check=True,
    ).stdout.decode()
    flash_leds = re.findall(r'led-controller@ee00\s*\{[^{}]*\bled-0\s*\{([^{}]*)\}', tree)
    if len(flash_leds) != 1:
        raise SystemExit('Could not identify the single PM8550 flash LED in the packaged DTB')
    led = flash_leds[0]
    properties = (
        r'\bfunction\s*=\s*"flash";',
        r'\bcolor\s*=\s*<0x00>;',
        r'\bled-sources\s*=\s*<0x01\s+0x02>;',
    )
    if not all(re.search(pattern, led) for pattern in properties):
        raise SystemExit('The packaged DTB has unexpected PM8550 torch properties')
    if 'function-enumerator' in led:
        raise SystemExit('The packaged DTB would register white:flash-0 instead of white:flash')
    print('Packaged Salami DTB: white:flash, PM8550 channels 1 and 2')


if __name__ == '__main__':
    main()
