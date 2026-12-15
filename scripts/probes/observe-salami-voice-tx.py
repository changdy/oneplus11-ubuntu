#!/usr/bin/env python3
"""Read the PHB110 voice TX gate state without opening an audio stream."""
import argparse
from pathlib import Path
import re
import subprocess
import time

PCM = Path('/proc/asound/card0/pcm5c/sub0/status')
REGMAP = Path('/sys/kernel/debug/regmap/6ae0000.codec-tx_macro')


def mute_bits(regmap):
    # Installed lpass-tx-macro.c: offsets 0x400/480, PGA mute bit 4,
    # max register 0xb80, stride 4, 32-bit values. These are regmap
    # values (possibly cached), not measurements of the speech signal.
    rows = []
    for line in (regmap / 'range').read_text().splitlines():
        start, end = (int(n, 16) for n in line.split('-'))
        if start % 4 or end % 4 or not 0 <= start <= end <= 0xb80 or (rows and start <= rows[-1]):
            raise ValueError('Unexpected LPASS register ranges')
        rows.extend(range(start, end + 1, 4))
    width = len(b'400: 00000000\n')
    values = []
    with (regmap / 'registers').open('rb', buffering=0) as registers:
        for address in (0x400, 0x480):
            registers.seek(width * rows.index(address))
            line = registers.read(width)
            match = re.fullmatch(rb'([0-9a-f]{3}): ([0-9a-f]{8})\n', line)
            if not match or int(match[1], 16) != address:
                raise ValueError('Unexpected LPASS register format')
            values.append(bool(int(match[2], 16) & 0x10))
    return tuple(values)


def capture_switch():
    result = subprocess.run(['/usr/lib/salami/voice/amixer', '-c', '0', 'cget',
                             "name='TX_AIF1 Capture Switch'"],
                            text=True, capture_output=True, timeout=2)
    state = re.search(r': values=(on|off)\s*$', result.stdout)
    return state[1] if result.returncode == 0 and state else 'unavailable'


def running():
    return PCM.read_text().splitlines()[0].split()[-1] == 'RUNNING'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--wait', type=int, default=0, help='seconds to wait for an existing voice TX stream')
    args = parser.parse_args()
    if not 0 <= args.wait <= 180:
        parser.error('wait must be in 0..180 seconds')
    if ('oneplus,salami' not in Path('/proc/device-tree/compatible').read_text().split('\0')
            or Path('/proc/asound/card0/id').read_text().strip() != 'salamisnd'
            or 'MultiMedia6 Capture' not in Path('/proc/asound/pcm').read_text()):
        raise SystemExit('Installed Salami voice card required')
    end = time.monotonic() + args.wait
    while not running() and time.monotonic() < end:
        time.sleep(.2)
    if not running():
        print('Voice TX inactive. TX_AIF1 Capture Switch:', capture_switch())
        return
    # Allow for the driver's 100 ms AMIC startup mute. Discard a sample if
    # the call ends during the read. Do not inspect idle register values.
    for _ in range(3):
        time.sleep(.4)
        if not running():
            return
        switch = capture_switch()
        try:
            bits = mute_bits(REGMAP)
        except (OSError, ValueError):
            bits = 'unavailable'
        if running():
            print('Voice TX running. TX_AIF1 Capture Switch:', switch,
                  'regmap mute (DEC0, DEC1):', bits, flush=True)


if __name__ == '__main__':
    main()
