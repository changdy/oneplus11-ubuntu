#!/usr/bin/env python3
"""Native and ARM64 tests of the actual diagnostic packet and callback code."""
from pathlib import Path
import runpy
import subprocess
import tempfile
from unittest.mock import Mock, patch

HERE = Path(__file__).resolve().parent


def test_transport():
    src = (HERE / 'salami-voice-status.c').read_text()
    transport = src[src.index('static atomic_t token'):src.index('static int voice_status_show')]
    with tempfile.TemporaryDirectory() as temp:
        exe = Path(temp) / 'status'
        (Path(temp) / 'transport.h').write_text(transport)
        fmt = (HERE / 'salami-voice-format.c').read_text()
        (Path(temp) / 'format-wire.h').write_text(fmt[fmt.index('#define SET_FORMAT_CMD'):
                                                      fmt.index('static int __init format_init')])
        stubs = Path(__file__).with_suffix('.c').read_text().split('static int gpr_send_port_pkt')[0]
        (Path(temp) / 'gpr-stubs.h').write_text(stubs)
        for cc, runner in [('gcc', []), ('aarch64-linux-gnu-gcc', ['qemu-aarch64-static'])]:
            subprocess.run([cc, '-std=gnu11', '-static', '-Wall', '-Wextra', '-Werror',
                            '-Wno-unused-parameter', '-O2', '-I', temp, Path(__file__).with_suffix('.c'),
                            '-o', exe], check=True)
            subprocess.run([*runner, exe], check=True)
            subprocess.run([cc, '-std=gnu11', '-static', '-Wall', '-Wextra', '-Werror',
                            '-Wno-unused-parameter', '-O2', '-I', temp, '-I', HERE,
                            HERE / 'test-phb110-voice-format.c', '-o', exe], check=True)
            subprocess.run([*runner, exe], check=True)


def test_guard():
    snapshot = runpy.run_path(str(HERE / 'observe-phb110-voice-status.py'))['snapshot']
    for states, channels, vsid, running, reads, ok in (
        ([4], 2, 0, True, 1, True), ([7, 4], 1, 0, True, 1, True),
        ([], 2, 0, True, 0, False), ([3], 2, 0, True, 0, False),
        ([4, 5], 2, 0, True, 0, False), ([4], 0, 0, True, 0, False),
        ([4], 2, 2, True, 0, False), ([4], 2, 0, False, 0, False),
        ([4], 2, 0, True, 1, False),
    ):
        status = Mock()
        status.read_text.return_value = 'keys=2'
        pcm = Mock()
        pcm.read_text.return_value = 'state: RUNNING' if running else 'closed'

        def prop(path, interface, name):
            if name == 'Calls':
                return range(len(states))
            assert name == 'State'
            return 7 if not ok and status.read_text.called else states[path]

        def command(*args):
            if args[0] == 'mmcli':
                return '{"modem-list":["modem"]}'
            assert args[3] == 'cget'
            return '  : values=%d\n' % (vsid if 'VSID' in args[-1] else channels)

        with patch.dict(snapshot.__globals__, STATUS=status, preflight=lambda: 'trial', command=command,
                        property_value=prop, Path=Mock(return_value=pcm)):
            try:
                value = snapshot()
            except ValueError:
                assert not ok
            else:
                assert ok and value == 'topology=trial\nkeys=2'
            assert status.read_text.call_count == reads
    print('PASS one active call, reject ringing/held/loopback/inactive PCM/late mode/end during read')


if __name__ == '__main__':
    test_transport()
    test_guard()
