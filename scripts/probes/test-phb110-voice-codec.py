#!/usr/bin/env python3
"""Replay metadata only. Test QMI event selection and check a saved status snapshot."""
from pathlib import Path
from struct import pack
import runpy
import sys
import re

here = Path(__file__).resolve().parent
api = runpy.run_path(str(here / 'phb110-voice-codec.py'))
topology = runpy.run_path(str(here / 'test-phb110-voice-topology.py'))


def test_events():
    assert api['SUBSCRIBE'].hex() == '1301000115010001'
    state = {6: {'direction': 1, 'state': 'conversation'}}
    sample = {0x10: pack('<I', 4), 0x11: pack('<I', 7), 0x12: pack('<I', 16000), 0x13: b'\6'}
    for changed in ({}, {6: {'direction': 1, 'state': 'end'}}, {7: state[6]},
                    {6: {'direction': 2, 'state': 'conversation'}},
                    {6: {'direction': 1, 'state': 'hold'}}, {**state, 7: state[6]}):
        s = api['Speech']()
        assert s.event(sample) is None
        s.update(state)
        assert s.event({**sample, 0x13: b'\7'}) is None
        assert s.event({0x11: sample[0x11]}) is None
        assert s.event({0x11: sample[0x11], 0x13: b'\6'}).endswith('encoder_hz=unknown')
        assert s.event({0x12: pack('<I', 44100), 0x13: b'\6'}).endswith('encoder_hz=unknown')
        assert s.event(sample) == 'VOICE speech codec=7 encoder_hz=16000'
        assert s.event(sample) is None
        try:
            s.event({**sample, 0x12: b'\1'})
        except ValueError:
            assert s.latest is None
        else:
            raise AssertionError('truncated event accepted')
        s.update(changed)
        s.update(state)
        assert s.event(sample) is None and s.latest is None
    s = api['Speech'](2)
    for stage in ('setup', 'incoming', 'conversation'):
        s.update({6: {'direction': 2, 'state': stage}})
        s.event(sample)
        assert s.latest == (7, 16000)
    s.update(state)
    assert s.latest is None and s.disabled
    print('PASS speech TLVs, subscription, both directions, malformed/unknown rates, hold, replacement, teardown')


def compare(directory, log):
    for group, modules in ((0x400c, (0x4197, 0x4198)), (0x400d, (0x4288, 0x458b))):
        topology['check_calibration'](directory / f'vcpm-cal-{group:04x}.bin', group, modules)
    raw = log.read_text()
    assert len(re.findall(r'^(?:CT|Callback) active status topology=', raw, re.M)) == 1
    # This is a comparison with the four rate-keyed rows. A module's native
    # input may differ. Do not use the tone generator as a network-rate probe.
    rows = re.findall(r'^iid=([0-9a-f]+) pid=08001024 sg=0000 mfc_output_rate=(\d+) bits=(\d+) channels=(\d+)$',
                      raw, re.M)
    actual = {int(iid, 16): (int(hz), int(bits), int(ch)) for iid, hz, bits, ch in rows}
    assert len(rows) == len(actual) and {0x4197, 0x4198} <= set(actual) <= {0x4197, 0x4198, 0x458b, 0x4288}
    for missing in sorted({0x4197, 0x4198, 0x458b, 0x4288} - actual.keys()):
        print(f'MFC {missing:04x} unavailable or not queried')
    values = re.findall(r'^VOICE speech codec=\S+ encoder_hz=(\S+)$', raw, re.M)
    expected = {int(value) for value in values if value != 'unknown'}
    if len(expected) == 1 and 'unknown' not in values:
        print('Reported speech encoder rate', next(iter(expected)))
    else:
        print('No unique network encoder rate in capture')
        expected = set(api['RATES'])
    assert expected <= set(api['RATES'])
    for iid, fmt in sorted(actual.items()):
        match = [r for r in sorted(expected) if fmt == (r, 16, 1)]
        print(f'MFC {iid:04x} observed {fmt}, compatible rate-keyed rows {match}')
    print('Matching rows for observed converters',
          [r for r in sorted(expected) if set(actual.values()) == {(r, 16, 1)}])


if __name__ == '__main__':
    if not __debug__ or len(sys.argv) not in (1, 3):
        sys.exit('Usage: test-phb110-voice-codec.py [CAL_DIRECTORY CT_LOG]')
    test_events()
    if len(sys.argv) == 3:
        compare(*map(Path, sys.argv[1:]))
