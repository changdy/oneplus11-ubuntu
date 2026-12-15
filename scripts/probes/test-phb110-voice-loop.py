#!/usr/bin/env python3
"""On the synthetic QEMU guest only, verify PCM data across the kernel ALSA loopback."""
import ctypes as c
from pathlib import Path
import runpy
import time

def main():
    if (not __debug__ or not Path('/rates.ko').is_file()
            or Path('/proc/asound/card0/id').read_text().strip() != 'Loopback'
            or 'oneplus,salami' in Path('/proc/device-tree/compatible').read_text().split('\0')):
        raise SystemExit('Requires QEMU with a synthetic sound card')
    source = runpy.run_path('/tones.py')
    voice = runpy.run_path('/usr/lib/salami/voice-audio')
    play = source['play']
    # Never dispatch the modem API. Replace the call guard and device selector
    # only in this isolated VM, where card 0 is snd-aloop with one substream.
    signal = source['signal_pcm']()
    play.__globals__.update(device=lambda card: 0, guard=lambda *args, **kw: lambda: True,
                            signal_pcm=lambda: signal)
    lib = voice['lib']
    lib.snd_pcm_readi.argtypes = [c.c_void_p, c.c_void_p, c.c_ulong]
    lib.snd_pcm_readi.restype = c.c_long
    sink = voice['open_pcm']('0', 1, 1)
    try:
        voice['configure_pcm'](sink, periods=400)
        voice['alsa_call']('snd_pcm_start', sink)
        play(voice, 'synthetic', 'synthetic', '0')
        time.sleep(.08)
        buffer = c.create_string_buffer(4 * 400 * 480)
        count = lib.snd_pcm_readi(sink, buffer, len(buffer) // 4)
        assert count > 0, count
        # Exclude leading and trailing silence. Preserve every inter-note gap.
        expected = signal[2*24*480:2*168*480].tobytes()
        offset = buffer.raw[:4*count].find(expected)
        assert offset >= 0 and offset % 4 == 0, (count, offset)
        print('PHB110-VOICE-LOOP-OK 69120 exact stereo frames including both gaps')
    finally:
        lib.snd_pcm_close(sink)


if __name__ == '__main__':
    main()
