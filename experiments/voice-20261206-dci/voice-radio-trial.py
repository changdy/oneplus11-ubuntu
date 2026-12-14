#!/usr/bin/env python3
"""Prepare the external Salami voice trial with a private, volatile NV copy."""

import argparse
import hashlib
import os
from pathlib import Path
import runpy
import shutil
import stat
import subprocess


BUILD = 'phosh-adsp-voice-f0dde104-20261205T162323Z'
RELEASE = '7.3.5-salami-phosh-adsp-voice'
FIRMWARE = Path('/usr/lib/firmware/qcom/sm8550/oneplus/salami')
STAGED = Path('/usr/lib/salami/voice-radio-firmware')
RUNTIME = Path('/run/salami-voice-radio')
READY = RUNTIME / 'ready'
MODEM_IMAGE_BYTES = 307261440
MODEM_IMAGE_SHA256 = 'ae9c2fef1df72e46a3a9ead3eda34ee9d1a7333787bfa21f829b4c13bbc21bb1'
NV = {
    'modemst1': ('modem_fs1', 3145728),
    'modemst2': ('modem_fs2', 3145728),
    'fsg': ('modem_fsg', 3145728),
    'fsc': ('modem_fsc', 131072),
    'oplusstanvbk_a': ('oem_stanvbk', 20971520),
    'oplusdycnvbk': ('oem_dycnvbk', 20971520),
}


def command(*args):
    return subprocess.check_output(args, text=True, timeout=30).strip()


def verify_external_root():
    if os.geteuid() != 0 or os.uname().release != RELEASE:
        raise RuntimeError('Boot the matching Salami voice candidate first')
    dt = Path('/sys/firmware/devicetree/base/compatible').read_bytes().split(b'\0')
    if dt[0] != b'oneplus,salami' or Path('/etc/salami-voice-radio-build').read_text().strip() != BUILD:
        raise RuntimeError('Salami and the matching voice trial build are required')
    source, fstype = command('findmnt', '-nro', 'MAJ:MIN,FSTYPE', '--target', '/').split()
    sysfs = (Path('/sys/dev/block') / source).resolve(strict=True)
    if fstype != 'ext4' or not (sysfs / 'partition').is_file():
        raise RuntimeError('Expected an ext4 root on a USB partition')
    if not any((parent / 'subsystem').resolve().name == 'usb' for parent in sysfs.parents):
        raise RuntimeError('The root partition is not on USB')
    if command('lsblk', '-dnro', 'PARTLABEL', '/dev/block/' + source) != 'salami_phosh_usb':
        raise RuntimeError('The root partition label is not salami_phosh_usb')
    if command('findmnt', '-nro', 'FSTYPE', '--mountpoint', '/run') != 'tmpfs':
        raise RuntimeError('The voice trial requires a tmpfs /run')


def stock_partition(label, size):
    device = (Path('/dev/disk/by-partlabel') / label).resolve(strict=True)
    identity = device.stat()
    if not stat.S_ISBLK(identity.st_mode):
        raise RuntimeError(f'{label} is not a block device')
    major_minor = f'{os.major(identity.st_rdev)}:{os.minor(identity.st_rdev)}'
    sysfs = (Path('/sys/dev/block') / major_minor).resolve(strict=True)
    if '1d84000.ufshc' not in sysfs.parts:
        raise RuntimeError(f'{label} is not on the internal Salami UFS controller')
    if command('blockdev', '--getro', device) != '1' or int(command('blockdev', '--getsize64', device)) != size:
        raise RuntimeError(f'{label} has an unexpected size or is writable')
    return device


def verify_stock_modem():
    digest = hashlib.sha256()
    remaining = MODEM_IMAGE_BYTES
    with stock_partition('modem_a', 314572800).open('rb') as image:
        while remaining:
            block = image.read(min(1 << 20, remaining))
            if not block:
                raise RuntimeError('The stock modem image ended early')
            digest.update(block)
            remaining -= len(block)
    if digest.hexdigest() != MODEM_IMAGE_SHA256:
        raise RuntimeError('The stock modem does not match the verified ColorOS 15 831 image')


def verify_ready():
    if READY.read_text().strip() != BUILD or not os.path.ismount(FIRMWARE):
        raise RuntimeError('Run voice-radio-trial prepare on the external root first')
    for name, size in NV.values():
        target = RUNTIME / 'nv' / name
        if target.is_symlink() or not target.is_file() or target.stat().st_size != size:
            raise RuntimeError(f'Invalid volatile NV file {name}')


def prepare():
    if READY.exists():
        verify_ready()
        return
    if RUNTIME.exists() or os.path.ismount(FIRMWARE):
        raise RuntimeError('A previous preparation is incomplete. Reboot the temporary candidate before retrying.')
    verify_stock_modem()
    sources = [(stock_partition(label, size), name, size) for label, (name, size) in NV.items()]
    RUNTIME.mkdir(mode=0o700)
    nv = RUNTIME / 'nv'
    nv.mkdir(mode=0o700)
    mounted = False
    try:
        for source, name, size in sources:
            target = nv / name
            with source.open('rb') as contents, target.open('xb') as output:
                os.fchmod(output.fileno(), 0o600)
                shutil.copyfileobj(contents, output)
            if target.stat().st_size != size:
                raise RuntimeError(f'Short read from {source.name}')
        firmware = RUNTIME / 'firmware'
        shutil.copytree(FIRMWARE, firmware, symlinks=True)
        if any((firmware / name.name).exists() for name in STAGED.iterdir()):
            raise RuntimeError('The staged radio firmware overlaps the external root firmware')
        shutil.copytree(STAGED, firmware, dirs_exist_ok=True)
        command('mount', '--bind', firmware, FIRMWARE)
        mounted = True
        READY.write_text(BUILD + '\n')
    except BaseException:
        if mounted:
            command('umount', FIRMWARE)
        shutil.rmtree(RUNTIME)
        raise
    print('Verified ColorOS 15 831 modem firmware and prepared private NV in RAM')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('operation', choices=('prepare', 'verify', 'initialize-sim'))
    args = parser.parse_args()
    verify_external_root()
    if args.operation == 'prepare':
        prepare()
    else:
        verify_ready()
        if args.operation == 'initialize-sim':
            runpy.run_path('/usr/lib/salami/cellular-runtime')['initialize_sim']()


if __name__ == '__main__':
    main()
