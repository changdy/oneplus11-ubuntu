#!/usr/bin/env python3
"""No hardware or calls. Check the ringtone / voice transition."""
from pathlib import Path
import runpy
from tempfile import TemporaryDirectory
from unittest.mock import Mock, patch

voice = runpy.run_path(str(Path(__file__).resolve().parents[1] / 'salami-voice-audio.py'))
idle = voice['idle_speaker']
wait = voice['wait_for_speaker']
props = {'media.class': 'Audio/Sink', 'api.alsa.path': 'hw:salamisnd,0',
         'node.name': 'alsa_output.platform-sound.HiFi__Speaker__sink'}


def node(state, **kw):
    return {'type': 'PipeWire:Interface:Node', 'id': 52, 'info': {'state': state, 'props': dict(props, **kw)}}


assert idle([node('idle')]) == 52
for state in ('running', 'suspended', 'error'):
    assert idle([node(state)]) is None
for key in props:
    assert idle([node('idle', **{key: 'other'})]) is None

with TemporaryDirectory() as name:
    card = Path(name) / 'card0'
    card.mkdir()
    (card / 'id').write_text('salamisnd')
    pcm = [card / f'pcm{i}p/sub0/status' for i in (0, 1)]
    for status in pcm:
        status.parent.mkdir(parents=True)
        status.write_text('closed\n')
    clock = Mock()
    clock.t = 0
    clock.monotonic = lambda: clock.t
    clock.sleep = lambda n: setattr(clock, 't', clock.t + n)
    release = Mock()
    state = Mock(return_value=4)
    with patch.dict(wait.__globals__, Path=lambda _: Path(name), time=clock,
                    release_idle_speaker=release, call_state=state):
        assert wait('0', 'modem', 'call') and clock.t == 0 and not release.called
        pcm[0].write_text('state: RUNNING\n')
        def suspend():
            if release.call_count == 2:
                pcm[0].write_text('closed\n')
                return True
            return False
        release.side_effect = suspend
        assert wait('0', 'modem', 'call') and release.call_count == 2
        pcm[0].write_text('state: RUNNING\n')
        state.return_value = 7
        assert not wait('0', 'modem', 'call') and release.call_count == 2
        state.return_value = 4
        release.side_effect = OSError()
        assert wait('0', 'modem', 'call') and 6.5 <= clock.t < 7
        with patch.dict(wait.__globals__, stop_requested=True):
            assert not wait('0', 'modem', 'call')
print('PASS idle-only suspend, other outputs, immediate start, ringtone release, hangup, bounded fallback, stop')
