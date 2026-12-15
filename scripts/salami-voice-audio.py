#!/usr/bin/env python3
"""Test the Salami DSP voice path with a local loopback or an active call."""
import argparse
from contextlib import contextmanager
import ctypes as c
import fcntl
import json
import os
from pathlib import Path
import pwd
import re
import signal
import subprocess
import tempfile
import time

lib = c.CDLL('libasound.so.2')
ptr, pp = c.c_void_p, c.POINTER(c.c_void_p)
uint, integer, frames = c.c_uint, c.c_int, c.c_ulong
for name, parameters in {
    'snd_pcm_open': [pp, c.c_char_p, integer, integer],
    'snd_pcm_close': [ptr],
    'snd_pcm_hw_params_malloc': [pp],
    'snd_pcm_hw_params_any': [ptr, ptr],
    'snd_pcm_hw_params_set_access': [ptr, ptr, integer],
    'snd_pcm_hw_params_set_format': [ptr, ptr, integer],
    'snd_pcm_hw_params_set_channels': [ptr, ptr, uint],
    'snd_pcm_hw_params_set_rate': [ptr, ptr, uint, integer],
    'snd_pcm_hw_params_set_period_size': [ptr, ptr, frames, integer],
    'snd_pcm_hw_params_set_periods': [ptr, ptr, uint, integer],
    'snd_pcm_hw_params': [ptr, ptr],
    'snd_pcm_sw_params_malloc': [pp],
    'snd_pcm_sw_params_current': [ptr, ptr],
    'snd_pcm_sw_params_get_boundary': [ptr, c.POINTER(frames)],
    'snd_pcm_sw_params_set_start_threshold': [ptr, ptr, frames],
    'snd_pcm_sw_params_set_stop_threshold': [ptr, ptr, frames],
    'snd_pcm_sw_params': [ptr, ptr],
    'snd_pcm_start': [ptr],
}.items():
    getattr(lib, name).argtypes = parameters
    getattr(lib, name).restype = integer
lib.snd_pcm_hw_params_free.argtypes = [ptr]
lib.snd_pcm_hw_params_free.restype = None
lib.snd_pcm_sw_params_free.argtypes = [ptr]
lib.snd_pcm_sw_params_free.restype = None
lib.snd_strerror.argtypes = [integer]
lib.snd_strerror.restype = c.c_char_p

PLAYBACK_ROUTE = ('SECONDARY_MI2S_RX Audio Mixer MultiMedia5','1,1')
VOICE_ROUTES = (
    ('MultiMedia6 Mixer TX_CODEC_DMA_TX_3','1,1'),
    ('TX DEC0 MUX','SWR_MIC'),
    ('TX_AIF1_CAP Mixer DEC0','1'),
    ('ADC4 MUX','INP5'),
    ('ADC4_MIXER Switch','1'),
    ('ADC4 Switch','1'),
    ('ADC3 Switch','1'),
    ('TX DEC1 MUX','SWR_MIC'),
    ('TX_AIF1_CAP Mixer DEC1','1'),
    ('ADC1_MIXER Switch','1'),
    ('ADC1 Switch','1'),
)
MIC_INPUTS = {
    'stereo': ('SWR_MIC1', 'SWR_MIC0'),
    'main': ('SWR_MIC0', 'SWR_MIC0'),
    'secondary': ('SWR_MIC1', 'SWR_MIC1'),
}
STOCK_MIC_GAIN = (
    ('ADC1 Volume', '6'),
    ('ADC4 Volume', '6'),
    ('TX_DEC0 Volume', '84'),
    ('TX_DEC1 Volume', '84'),
)

def alsa_call(name, *args):
    result = getattr(lib, name)(*args)
    if result < 0:
        raise RuntimeError(f'{name}: {lib.snd_strerror(result).decode()}')

def open_pcm(card, device, direction):
    pcm = ptr()
    alsa_call('snd_pcm_open', c.byref(pcm), f'hw:{card},{device}'.encode(), direction, 1)  # SND_PCM_NONBLOCK
    return pcm


def configure_pcm(pcm, channels=2, *, periods=2):
    # q6apm_dai_hardware_voice fixes the token period at 1920 bytes.
    # The driver also forwards the TX channel count to VCPM. Selecting a
    # different physical microphone alone does not change that count.
    if channels not in (1, 2):
        raise ValueError('Expected one or two voice channels')
    period_frames = 1920 // (2 * channels)
    params = ptr()
    alsa_call('snd_pcm_hw_params_malloc', c.byref(params))
    try:
        alsa_call('snd_pcm_hw_params_any', pcm, params)
        alsa_call('snd_pcm_hw_params_set_access', pcm, params, 3)  # RW_INTERLEAVED
        alsa_call('snd_pcm_hw_params_set_format', pcm, params, 2)  # S16_LE
        alsa_call('snd_pcm_hw_params_set_channels', pcm, params, channels)
        alsa_call('snd_pcm_hw_params_set_rate', pcm, params, 48000, 0)
        alsa_call('snd_pcm_hw_params_set_period_size', pcm, params, period_frames, 0)
        alsa_call('snd_pcm_hw_params_set_periods', pcm, params, periods, 0)
        # Preparing starts the DSP front end. The LPASS backend still needs START.
        alsa_call('snd_pcm_hw_params', pcm, params)
    finally:
        lib.snd_pcm_hw_params_free(params)


def start_hostless(pcm, playback, explicit_start=False):
    if playback or explicit_start:
        # The DSP supplies the call samples. The kernel permits an empty ALSA
        # playback ring at START when the stop threshold equals its boundary.
        params = ptr()
        boundary = frames()
        alsa_call('snd_pcm_sw_params_malloc', c.byref(params))
        try:
            alsa_call('snd_pcm_sw_params_current', pcm, params)
            alsa_call('snd_pcm_sw_params_get_boundary', params, c.byref(boundary))
            if explicit_start:
                alsa_call('snd_pcm_sw_params_set_start_threshold', pcm, params, boundary)
            alsa_call('snd_pcm_sw_params_set_stop_threshold', pcm, params, boundary)
            alsa_call('snd_pcm_sw_params', pcm, params)
        finally:
            lib.snd_pcm_sw_params_free(params)
    alsa_call('snd_pcm_start', pcm)


def command(*args):
    result = subprocess.run(args,capture_output=True,text=True,timeout=12,check=False)
    if result.returncode:
        raise RuntimeError(f'{args[0]}: {result.stderr.strip()}')
    return result.stdout


def set_voice_output(card, output):
    controls = command('amixer', '-c', card, 'controls')
    slots = re.findall(r"name='(MultiMedia5(?: Playback)? Right Slot Switch)'", controls)
    if len(slots) != 1:
        raise RuntimeError('Exactly one MultiMedia5 right speaker slot control is required')
    value = 'on' if output == 'speaker' else 'off'
    command('amixer', '-q', '-c', card, 'cset', f"name='{slots[0]}'", value)
    print(f'Voice playback right speaker slot {value}', flush=True)


def voice_devices(inventory, selector):
    entries = re.findall(r'^(\d+)-(\d+):\s*(MultiMedia5 Playback|MultiMedia6 Capture)\b', inventory, re.M)
    cards = {}
    for card, device, stream in entries:
        index = int(card)
        if selector is not None:
            card_id = Path(f'/proc/asound/card{index}/id').read_text().strip()
            if selector not in (str(index), card_id):
                continue
        cards.setdefault(index, {})[stream] = int(device)
    duplex = [(index, streams) for index, streams in cards.items() if len(streams) == 2]
    if len(duplex) != 1:
        raise SystemExit('Exactly one card with both voice playback and capture PCMs is required')
    index, streams = duplex[0]
    return str(index), streams['MultiMedia5 Playback'], streams['MultiMedia6 Capture']


MM = 'org.freedesktop.ModemManager1'
ACTIVE = 4
RINGING_IN = 3
TERMINATED = 7
stop_requested = False


def call_property(path, interface, prop):
    response = subprocess.run(
        ['busctl', '--system', '--json=short', '--timeout=3s', 'get-property', MM, path, interface, prop],
        capture_output=True, text=True, timeout=5,
    )
    if response.returncode:
        raise RuntimeError(f'ModemManager {prop} query failed: {response.stderr.strip()}')
    return json.loads(response.stdout)['data']


def call_state(modem, call):
    try:
        return call_property(call, f'{MM}.Call', 'State')
    except RuntimeError:
        # A hangup can remove the call between reading Calls and querying State.
        if call not in call_property(modem, f'{MM}.Modem.Voice', 'Calls'):
            return None
        raise


def call_states(modem):
    calls = call_property(modem, f'{MM}.Modem.Voice', 'Calls')
    return [(path, call_state(modem, path)) for path in calls]


def wait_for_call(timeout, modem):
    deadline = time.monotonic() + timeout
    print('Waiting for an active ModemManager call', flush=True)
    while not stop_requested and time.monotonic() < deadline:
        active = [path for path, state in call_states(modem) if state == ACTIVE]
        if active:
            if len(active) != 1:
                raise RuntimeError('Exactly one active call is required for this trial')
            return active[0]
        time.sleep(0.25)
    if stop_requested:
        return None
    raise TimeoutError('No active call appeared before the audio trial timed out')


def require_idle_call_audio(modem):
    if any(state not in (None, TERMINATED) for _, state in call_states(modem)):
        raise RuntimeError('A call appeared during the loopback trial')


def hold_graph(modem, call, seconds, on_active=None):
    started = time.monotonic()
    while not stop_requested and (seconds is None or time.monotonic() - started < seconds):
        if call is None:
            require_idle_call_audio(modem)
        elif call_state(modem, call) != ACTIVE:
            print('Selected call is no longer active', flush=True)
            return
        if on_active is not None:
            on_active()
        time.sleep(0.25)


def wait_for_answer(modem, call, deadline):
    """Bound a one-call pre-answer trial. Never answer the call here."""
    while not stop_requested and time.monotonic() < deadline:
        state = call_state(modem, call)
        if state == ACTIVE:
            return True
        if state != RINGING_IN:
            break
        time.sleep(0.08)
    return False


def interrupt(*_):
    global stop_requested
    # Let an in-progress mixer restoration finish if hangup and SIGTERM coincide.
    stop_requested = True


def idle_speaker(nodes):
    """The voice DSP shares only the built-in HiFi output with the ringtone."""
    for node in nodes:
        if node.get('type') != 'PipeWire:Interface:Node':
            continue
        info = node.get('info', {})
        props = info.get('props', {})
        if (info.get('state') == 'idle' and props.get('media.class') == 'Audio/Sink'
                and props.get('api.alsa.path') == 'hw:salamisnd,0'
                and props.get('node.name') == 'alsa_output.platform-sound.HiFi__Speaker__sink'
                and type(node.get('id')) is int and node['id'] > 0):
            return node['id']
    return None


def release_idle_speaker():
    # Never run clients of the user's PipeWire server with the router's privileges.
    user = pwd.getpwnam('salami')
    runtime = f'/run/user/{user.pw_uid}'
    if not Path(runtime, 'pipewire-0').is_socket():
        return False
    def client(*args):
        return subprocess.run(
            args, user=user.pw_uid, group=user.pw_gid, extra_groups=[], cwd='/',
            env={'XDG_RUNTIME_DIR': runtime, 'HOME': user.pw_dir, 'LC_ALL': 'C', 'PATH': '/usr/bin'},
            stdin=subprocess.DEVNULL, capture_output=True, text=True, check=True, timeout=0.65,
        ).stdout
    node = idle_speaker(json.loads(client('/usr/bin/pw-dump')))
    if node is None or stop_requested:
        return False
    client('/usr/bin/pw-cli', 'send-command', str(node), 'Suspend', '{}')
    return True


def wait_for_speaker(card, modem, call):
    # APM must open the I2S sink in the same GRAPH_OPEN as MAILBOX_RX.
    # WirePlumber normally holds the idle ringtone PCM for five more seconds.
    base = Path('/proc/asound') / f'card{card}'
    if (base / 'id').read_text().strip() != 'salamisnd':
        return True
    playback = [base / f'pcm{i}p/sub0/status' for i in (0, 1)]
    start = time.monotonic()
    next_attempt = start
    attempts = 0
    waiting = False
    while not stop_requested:
        if all(p.read_text().strip() == 'closed' for p in playback):
            if waiting:
                print(f'HiFi playback closed after {time.monotonic()-start:.3f}s', flush=True)
            return not stop_requested and (not waiting or call_state(modem, call) == ACTIVE)
        now = time.monotonic()
        if now - start >= 6.5:
            print('HiFi playback still busy; continuing without interrupting media', flush=True)
            return call_state(modem, call) == ACTIVE
        if not waiting:
            print('Waiting for HiFi playback to release the speaker', flush=True)
            waiting = True
        if now >= next_attempt and attempts < 6:
            if call_state(modem, call) != ACTIVE:
                return False
            attempts += 1
            try:
                if release_idle_speaker():
                    print('Requested idle HiFi speaker suspend', flush=True)
            except (OSError, KeyError, ValueError, TypeError, AttributeError, subprocess.SubprocessError):
                # The greeter may have no user audio session. Wait for normal idle suspend.
                attempts = 6
            next_attempt = time.monotonic() + 0.12
        time.sleep(0.04)
    return False


@contextmanager
def lock_audio(*, retry_busy=False):
    with Path('/run/salami-voice-audio.lock').open('a') as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as error:
            # Only this failure is known to precede all mixer and DSP changes.
            if retry_busy:
                raise SystemExit(os.EX_TEMPFAIL) from error
            raise RuntimeError('Another voice audio helper already owns the mixer') from error
        yield


def main(*, test_source=None, before_tx_prepare=None, on_active=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--card', help='ALSA card index or ID. Defaults to the card providing both voice PCMs.')
    duration = parser.add_mutually_exclusive_group()
    duration.add_argument('--seconds', type=int, default=12)
    duration.add_argument('--until-hangup', action='store_true',
                          help='Keep the voice path open while the selected call remains active.')
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument('--loopback', action='store_true')
    mode.add_argument('--follow-call', action='store_true', help='Open audio only while a real call is active.')
    mode.add_argument('--active-call', metavar='CALL_PATH', help='Open audio for this already active ModemManager call.')
    mode.add_argument('--ringing-call', metavar='CALL_PATH',
                      help='Single incoming call trial. Prepare before answer, close after 6 seconds if unanswered.')
    parser.add_argument('--downlink-only', action='store_true',
                        help='Test only the receive graph of the selected active call.')
    parser.add_argument('--output', choices=('speaker', 'earpiece'),
                        help='Use both speakers or the top speaker alone. Calls default to both.')
    parser.add_argument('--mic', choices=MIC_INPUTS, default='stereo',
                        help='Select the sources of the two hardware decimators.')
    parser.add_argument('--tx-channels', type=int, choices=(1, 2), default=2,
                        help='Hostless voice TX channel count sent to VCPM. RX stays stereo.')
    parser.add_argument('--stock-mic-gain', action='store_true',
                        help='Use the COS15 handset microphone gain values for this trial.')
    parser.add_argument('--wait-timeout', type=int, default=90, help='Seconds to wait for a call with --follow-call.')
    args = parser.parse_args()
    if (test_source is not None or before_tx_prepare is not None or on_active is not None) and (
            not args.active_call or not args.until_hangup or args.downlink_only):
        parser.error('Voice callbacks require one selected active duplex call until hangup')
    if not 1 <= args.seconds <= 120:
        parser.error('--seconds must be between 1 and 120')
    if args.until_hangup and args.active_call is None:
        parser.error('--until-hangup requires --active-call')
    if args.downlink_only and args.active_call is None:
        parser.error('--downlink-only requires --active-call')
    if args.downlink_only and (args.stock_mic_gain or args.mic != 'stereo' or args.tx_channels != 2):
        parser.error('Microphone settings require capture')
    if 'oneplus,salami' not in Path('/proc/device-tree/compatible').read_text().split('\0'):
        raise SystemExit('Salami live hardware required')
    pcm_inventory = Path('/proc/asound/pcm').read_text()
    card, playback, capture = voice_devices(pcm_inventory, args.card)
    signal.signal(signal.SIGTERM, interrupt)
    signal.signal(signal.SIGINT, interrupt)
    if not 1 <= args.wait_timeout <= 180:
        parser.error('--wait-timeout must be between 1 and 180')
    call = None
    modem, = json.loads(command('mmcli', '-L', '-J'))['modem-list']
    if args.follow_call:
        call = wait_for_call(args.wait_timeout, modem)
        if call is None:
            return
    elif args.active_call is not None:
        if not re.fullmatch(r'/org/freedesktop/ModemManager1/Call/[0-9]+', args.active_call):
            parser.error('--active-call requires a ModemManager call object path')
        active = [path for path, state in call_states(modem) if state == ACTIVE]
        if active != [args.active_call]:
            raise RuntimeError('The selected call must be the only active call')
        call = args.active_call
    elif args.ringing_call is not None:
        call = args.ringing_call
        if not re.fullmatch(r'/org/freedesktop/ModemManager1/Call/[0-9]+', call):
            parser.error('--ringing-call requires a ModemManager call object path')
        if (call_states(modem) != [(call, RINGING_IN)] or
                call_property(call, f'{MM}.Call', 'Direction') != 1):
            raise RuntimeError('A single incoming ringing call is required')
        deadline = time.monotonic() + 6
    else:
        require_idle_call_audio(modem)
    expected = RINGING_IN if args.ringing_call else ACTIVE
    if call is not None and call_state(modem, call) != expected:
        raise RuntimeError('The call ended before audio setup could start')
    output = args.output or ('speaker' if call is not None else None)
    automatic = args.active_call is not None and args.until_hangup and not args.downlink_only
    with lock_audio(retry_busy=automatic), tempfile.TemporaryDirectory(prefix='salami-voice-audio-', dir='/run') as temp:
        if args.ringing_call:
            # The test controller must leave HiFi idle before the answer.
            # Do not pause an active ringtone or start a graph with no RX link.
            base = Path('/proc/asound') / f'card{card}'
            if any((base / f'pcm{i}p/sub0/status').read_text().strip() != 'closed' for i in (0, 1)):
                raise RuntimeError('Speaker busy before answer')
        elif call is not None and os.environ.get('SALAMI_VOICE_WAIT_SPEAKER') == '1':
            if not wait_for_speaker(card, modem, call):
                return
        state = str(Path(temp) / 'mixers.state')
        command('alsactl', '-f', state, 'store', card)
        streams = []
        try:
            routes = () if args.downlink_only else VOICE_ROUTES
            if not args.downlink_only:
                routes += tuple(zip(('TX SMIC MUX0', 'TX SMIC MUX1'), MIC_INPUTS[args.mic]))
            if args.stock_mic_gain:
                routes += STOCK_MIC_GAIN
            # Only the paired-session driver advertises this control. Both
            # it and Voice VSID are locked from first open to last close.
            if not args.downlink_only:
                controls = command('amixer', '-c', card, 'controls')
                if "name='Voice TX Channels'" in controls:
                    count = 'One' if args.tx_channels == 1 else 'Two'
                    routes += (('Voice TX Channels', count),)
                    print(f'Requesting VCPM setup before RX with {args.tx_channels} TX ch', flush=True)
            for name, value in (('Voice VSID', 'Loopback1' if args.loopback else 'Voice1'), PLAYBACK_ROUTE, *routes):
                if stop_requested:
                    return
                command('amixer', '-q', '-c', card, 'cset', f"name='{name}'", value)
            if not args.downlink_only:
                print(f'Voice microphone route: {args.mic}', flush=True)
            # Duplex TX open registers its calibration while both graphs are still unprepared.
            if stop_requested:
                return
            if args.ringing_call and (time.monotonic() >= deadline or
                                      call_states(modem) != [(call, RINGING_IN)]):
                return
            streams.append(open_pcm(card, playback, 0))
            if not args.downlink_only and not stop_requested:
                streams.append(open_pcm(card, capture, 1))
            # In the one-channel session follow giulia-voiced: open both
            # front ends, then finish RX (including LPASS START) before TX.
            # Preserve the tested duplex and receive-only paths otherwise.
            mono_tx = args.tx_channels == 1
            for index, pcm in enumerate(streams):
                if stop_requested:
                    return
                description = 'capture' if index else 'playback'
                channels = args.tx_channels if index else 2
                if index and before_tx_prepare is not None:
                    before_tx_prepare(modem, call, card)
                    if stop_requested:
                        return
                configure_pcm(pcm, channels)
                print(f'Voice {description} DSP graph prepared ({channels} ch)', flush=True)
                if mono_tx and not stop_requested:
                    start_hostless(pcm, playback=index == 0, explicit_start=True)
                    print(f'Voice {description} PCM started', flush=True)
            if not mono_tx:
                for index, pcm in enumerate(streams):
                    if stop_requested:
                        return
                    start_hostless(pcm, playback=index == 0)
                    print(f'Voice {"capture" if index else "playback"} PCM started', flush=True)
            if output is not None and not stop_requested:
                # The kernel rejects a voice slot change until the graph has started.
                set_voice_output(card, output)
            if args.ringing_call and not wait_for_answer(modem, call, deadline):
                return
            # Only the separate, explicitly launched test program supplies this callback.
            if test_source is not None and not stop_requested:
                test_source(modem, call, card)
            hold_graph(modem, call, None if args.until_hangup else args.seconds, on_active)
        finally:
            for pcm in reversed(streams):
                lib.snd_pcm_close(pcm)
            command('alsactl', '-f', state, 'restore', card)
            print('Voice streams closed and mixer values restored', flush=True)

if __name__ == '__main__':
    main()
