#!/usr/bin/env python3
"""Stage the vendor and ODM configuration for the Salami SSC RAM probe."""

import argparse
import shutil
from pathlib import Path


def copy_json(source, destination, *, preserve_times=False):
    files = [path for path in source.glob('*.json') if path.is_file() and not path.is_symlink()]
    if not files:
        raise ValueError(f'No sensor JSON files in {source}')
    copy = shutil.copy2 if preserve_times else shutil.copyfile
    for path in files:
        copy(path, destination / path.name)
    return len(files)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--separate-odm', action='store_true',
                        help='preserve both stock trees and mtimes for an ODM-aware FastRPC server')
    parser.add_argument('vendor_sensors', type=Path, help='verified Vendor etc/sensors directory')
    parser.add_argument('odm_config', type=Path, help='verified ODM etc/sensor/config directory')
    parser.add_argument('output', type=Path, help='new sensors directory in the RAM payload')
    args = parser.parse_args()

    vendor_config = args.vendor_sensors / 'config'
    manifest = vendor_config / 'json.lst'
    if manifest.is_symlink() or not manifest.is_file() or not manifest.stat().st_size:
        parser.exit(1, f'Missing stock sensor configuration list {manifest}\n')

    original = (args.vendor_sensors / 'sns_reg_config').read_text(encoding='utf-8')
    config_path = 'file=config=/odm/etc/sensor/config'
    entries = original.splitlines()
    if entries.count('file=input=json.lst') != 1 or entries.count(config_path) != 1:
        parser.exit(1, 'Unexpected stock sensor registry configuration\n')

    destination = args.output / 'config'
    destination.mkdir(parents=True)
    odm_destination = destination
    if args.separate_odm:
        odm_destination = args.output / 'odm-config'
        odm_destination.mkdir()
    vendor_count = copy_json(vendor_config, destination, preserve_times=args.separate_odm)
    odm_count = copy_json(args.odm_config, odm_destination, preserve_times=args.separate_odm)
    shutil.copyfile(manifest, destination / manifest.name)
    if args.separate_odm:
        shutil.copy2(args.vendor_sensors / 'sns_reg_config', args.output / 'sns_reg.conf')
    else:
        (args.output / 'sns_reg.conf').write_text(
            original.replace(config_path, 'file=config=/vendor/etc/sensors/config'), encoding='utf-8'
        )
    print(f'Staged {vendor_count} Vendor JSONs, {odm_count} ODM JSONs and the stock json.lst')


if __name__ == '__main__':
    main()
