#!/usr/bin/env python3
"""Align the two TX voice subgraph performance modes with COS15 831."""
from hashlib import sha256
from pathlib import Path
from struct import pack
import sys

BASE = '53f18ad3ade03b56710bc0fa0e0eb9609b948476e19a587e58da6067b7de54b7'
TX_MODE = '032bc4be3e34d5546aee6b773847c412d5b332fd9fb1bc3c85877de4098d9adb'


def convert(data):
    if sha256(data).hexdigest() != BASE:
        raise ValueError('Expected the exact PHB110 txsrc3 topology')
    for group in (0x400c, 0x400d):
        # Widget vendor array: subgraph, graph, performance mode, TX, voice.
        # 400c has 19 modules plus MultiMedia6 Mixer. 400d has 20 modules.
        def property_list(mode):
            return pack('<13I', 52, 4, 5, 2, group, 1, 5, 3, mode, 4, 1, 5, 3)

        if data.count(property_list(2)) != 20:
            raise ValueError('Unexpected TX subgraph declarations')
        data = data.replace(property_list(2), property_list(1))
    if sha256(data).hexdigest() != TX_MODE:
        raise ValueError('Unexpected TX mode topology')
    return data


if __name__ == '__main__':
    if len(sys.argv) != 3:
        sys.exit('Usage: phb110-voice-tx-mode.py TXSRC3_TPLG NEW_FILE')
    candidate = convert(Path(sys.argv[1]).read_bytes())
    with Path(sys.argv[2]).open('xb') as f:
        f.write(candidate)
    print('PHB110 TX mode', len(candidate), TX_MODE)
