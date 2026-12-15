#!/usr/bin/env python3
"""Passive QMI VOICE metadata for a single outgoing test or its callback.

No call control. Subscribe before dial. Never infer a sampling rate from a codec
name or an auxiliary MFC. Ignore indications that cannot be tied to this call.
"""
from pathlib import Path
import runpy
import socket
from struct import pack, unpack
import subprocess
import sys

# VOICE Indication Register 0x0003 (libqmi qmi-service-voice.json)
# and voice_speech_codec_info_ind_msg_data_v02 in voice_service_v02.c.
SPEECH = 0x0053
GET_ALL = 0x002f
SUBSCRIBE = b''.join(pack('<BHB', tag, 1, 1) for tag in (0x13, 0x15))
RATES = (8000, 16000, 32000, 48000)


def decode_speech(fields, picked):
    if picked is None or fields.get(0x13) != bytes([picked]):
        return None
    for tag in (0x10, 0x11, 0x12):
        if tag in fields and len(fields[tag]) != 4:
            raise ValueError('invalid speech parameter length')
    codec, = unpack('<I', fields.get(0x11, bytes(4)))
    rate, = unpack('<I', fields.get(0x12, bytes(4)))
    return codec or None, rate if rate in RATES else None


class Speech:
    def __init__(self, direction=1):
        if direction not in (1, 2):
            raise ValueError('invalid direction')
        self.direction = direction
        self.picked = None
        self.disabled = False
        self.latest = None

    def update(self, calls):
        if self.disabled or not calls:
            if self.picked is not None:
                self.disabled = True
        elif len(calls) != 1:
            self.disabled = True
        else:
            cid, call = next(iter(calls.items()))
            states = ('cc-in-progress', 'origination', 'alerting', 'conversation') if self.direction == 1 else (
                'setup', 'incoming', 'conversation')
            if call['direction'] != self.direction or call['state'] not in states:
                self.disabled = True
            elif self.picked is None:
                self.picked = cid
            elif cid != self.picked:
                self.disabled = True
        if self.disabled:
            self.latest = None

    def event(self, fields):
        if self.disabled:
            return
        try:
            value = decode_speech(fields, self.picked)
        except ValueError:
            self.latest = None
            raise
        if value is None or value == self.latest:
            return
        self.latest = value
        codec, rate = value
        return f'VOICE speech codec={codec or "unknown"} encoder_hz={rate or "unknown"}'


def check_idle():
    qmi = runpy.run_path('/usr/lib/salami/check-ims')
    listing = subprocess.check_output(['qrtr-lookup'], text=True, timeout=8)
    endpoint = qmi['qrtr_endpoint'](listing, 9, 0)
    with socket.socket(socket.AF_QIPCRTR, socket.SOCK_DGRAM) as sock:
        for tid in (1, 3):
            info = qmi['request'](sock, endpoint, tid, GET_ALL)
            if info.get(0x10, b'\0') != b'\0':
                raise RuntimeError('VOICE not idle')
            if tid == 1:
                qmi['request'](sock, endpoint, 2, 3, SUBSCRIBE)
    print('PASS idle VOICE subscription accepted, observer closed. No speech indication tested.')


if __name__ == '__main__':
    if sys.argv[1:] != ['--check-idle']:
        sys.exit('Usage: phb110-voice-codec.py --check-idle')
    check_idle()
