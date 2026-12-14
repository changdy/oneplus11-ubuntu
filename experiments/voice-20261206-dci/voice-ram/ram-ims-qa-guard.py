#!/usr/bin/env python3
"""Substitute virtual disks for the physical Salami hardware in the guest only."""

from pathlib import Path
import runpy


def verify_virtual_disks(lower):
    volume = (Path('/sys/dev/block') / lower['maj:min']).resolve(strict=True)
    disks = [Path(f'/run/luns/{index}').read_text().strip() for index in range(6)]
    if len(set(disks)) != 6 or volume.parent.name != disks[0] or volume.name != f'{disks[0]}14':
        raise RuntimeError('Unexpected virtual disk layout')
    readonly = [volume / 'ro', *(Path('/sys/class/block') / disk / 'ro' for disk in disks)]
    if any(path.read_text().strip() != '1' for path in readonly):
        raise RuntimeError('A virtual test disk is writable')


guard = runpy.run_path('/run/salami-dial-qa/verify-ram-voice.verified')
guard['verify_boot'].__globals__['verify_internal'] = verify_virtual_disks
raise SystemExit(guard['main']())
