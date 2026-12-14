#!/usr/bin/env python3
"""Refresh Qualcomm GNSS time/XTRA assistance without starting positioning.

Wire definitions: qualcomm-linux/location-apis-qcom, location_service_v02.h.
Uses QueryXtraInfo (0xb0) and InjectXtraData (0xa7) on this SM8450 firmware.
Only AFW registration is used; no master/privileged registration, RF/NV
configuration, engine-lock change, or location upload is performed.
"""

import argparse
import datetime
import hashlib
import socket
import struct
import subprocess
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

MAX_FILE_SIZE = 1024 * 1024


def tlv(tag, data):
    return struct.pack("<BH", tag, len(data)) + data


def number(tag, fmt, value):
    return tlv(tag, struct.pack(fmt, value))


def unpack_tlvs(data):
    fields = {}
    offset = 0
    while offset < len(data):
        if len(data) - offset < 3:
            raise ValueError("truncated QMI TLV header")
        tag, length = struct.unpack_from("<BH", data, offset)
        offset += 3
        if length > len(data) - offset or tag in fields:
            raise ValueError("truncated or duplicate QMI TLV")
        fields[tag] = data[offset:offset + length]
        offset += length
    return fields


def discover(node):
    ports = []
    for line in subprocess.check_output(["qrtr-lookup"], text=True).splitlines():
        parts = line.split()
        if len(parts) >= 5 and all(part.isdigit() for part in parts[:5]):
            service, _, instance, found_node, port = map(int, parts[:5])
            if (service, instance, found_node) == (16, 0, node):
                ports.append(port)
    if len(ports) != 1:
        raise RuntimeError(f"expected one LOC endpoint on node {node}, found {ports}")
    return node, ports[0]


class Loc:
    def __init__(self, peer):
        self.peer = peer
        self.sock = socket.socket(socket.AF_QIPCRTR, socket.SOCK_DGRAM)
        self.sock.settimeout(0.5)
        self.transaction = 0

    def command(self, message, payload=b"", indication=True):
        self.transaction = self.transaction % 65535 + 1
        transaction = self.transaction
        self.sock.sendto(struct.pack("<BHHH", 0, transaction, message, len(payload)) + payload, self.peer)
        reply = None
        accepted = False
        deadline = time.monotonic() + 10
        while time.monotonic() < deadline:
            try:
                data, peer = self.sock.recvfrom(65535)
            except socket.timeout:
                continue
            # QRTR flow-control notifications may have no QMI header.
            if peer != self.peer or len(data) < 7:
                continue
            flags, received_txn, received_msg, length = struct.unpack_from("<BHHH", data)
            if len(data) != 7 + length:
                raise ValueError("QMI payload length mismatch")
            if received_msg != message:
                continue
            fields = unpack_tlvs(data[7:])
            if flags == 2 and received_txn == transaction:
                if len(fields.get(2, b"")) != 4:
                    raise ValueError("missing QMI result")
                result, error = struct.unpack("<HH", fields[2])
                if result:
                    raise RuntimeError(f"QMI {message:#06x}: protocol error {error}")
                accepted = True
            elif flags == 4:
                # An indication may arrive before its response. Only one
                # request is in flight, and part numbers are checked below.
                reply = fields
            if accepted and (reply is not None or not indication):
                if indication:
                    if len(reply.get(1, b"")) != 4:
                        raise ValueError("missing LOC indication status")
                    status = struct.unpack("<I", reply[1])[0]
                    if status:
                        raise RuntimeError(f"QMI {message:#06x}: indication status {status}")
                return reply
        raise TimeoutError(f"QMI {message:#06x}: response/indication timeout")


def validity(fields):
    if len(fields.get(0x10, b"")) != 10:
        raise ValueError("missing assistance validity")
    # This field uses Unix seconds; InjectUtcTime uses milliseconds.
    start, hours = struct.unpack("<QH", fields[0x10])
    return start, start + hours * 3600


def server_urls(fields):
    data = fields.get(2, b"")
    if len(data) < 15 or not struct.unpack_from("<I", data)[0] & 4:
        raise ValueError("firmware did not provide XTRA servers")
    # reportMask:u32, absolute age:u16, relative age:u64, server array.
    count = data[14]
    if not 1 <= count <= 3:
        raise ValueError("unexpected XTRA server count")
    offset = 15
    urls = []
    for _ in range(count):
        if offset >= len(data):
            raise ValueError("truncated XTRA server list")
        length = data[offset]
        offset += 1
        if not length or offset + length > len(data):
            raise ValueError("invalid XTRA server length")
        url = data[offset:offset + length].decode("ascii")
        offset += length
        parts = urllib.parse.urlsplit(url)
        if parts.scheme != "https" or not parts.hostname or parts.username or parts.password:
            raise ValueError("XTRA download requires an HTTPS URL without userinfo")
        urls.append(url)
    return urls


class HttpsOnly(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        if urllib.parse.urlsplit(newurl).scheme != "https":
            raise ValueError("refusing a non-HTTPS redirect")
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def download(urls):
    opener = urllib.request.build_opener(HttpsOnly())
    errors = []
    for url in urls:
        host = urllib.parse.urlsplit(url).hostname
        try:
            # Default SSL verification is retained. No location is sent.
            with opener.open(url, timeout=20) as response:
                data = response.read(MAX_FILE_SIZE + 1)
            if not 1024 <= len(data) <= MAX_FILE_SIZE:
                raise ValueError("assistance download has an unexpected size")
            print(f"Downloaded {len(data)} bytes from {host}", flush=True)
            return data
        except (OSError, ValueError, urllib.error.URLError) as error:
            errors.append(f"{host}: {type(error).__name__}")
    raise RuntimeError("XTRA downloads failed: " + "; ".join(errors))


def inject(loc, data):
    if not 1024 <= len(data) <= MAX_FILE_SIZE:
        raise ValueError("assistance file must be between 1 KiB and 1 MiB")
    total = (len(data) + 1023) // 1024
    for part_number in range(1, total + 1):
        chunk = data[(part_number - 1) * 1024:part_number * 1024]
        payload = (number(1, "<I", len(data)) + number(2, "<H", total)
                   + number(3, "<H", part_number)
                   + tlv(4, struct.pack("<H", len(chunk)) + chunk) + number(0x10, "<I", 0))
        reply = loc.command(0xa7, payload)
        if reply.get(0x10) != struct.pack("<H", part_number):
            raise ValueError("assistance part acknowledgment mismatch")
    print(f"Injected {total} parts; every response and indication succeeded", flush=True)


def register(c, afw, mask=7):
    payload=number(1,'<Q',mask)
    if afw:
        payload+=tlv(16,b"MM")+number(17,'<I',1)+number(18,'<B',0)
    c.command(0x21,payload,False)

import collections
import math
import re
import signal
import sys

def lock():
    value = subprocess.check_output(['qmicli','-d','qrtr://0','--loc-get-engine-lock'],text=True,timeout=12)
    result = value.strip().split()[-1]
    if result not in ('all','mt','mi','none'):
        raise ValueError('bad engine lock response')
    return result

def switch(target):
    subprocess.run(['qmicli','-d','qrtr://0','--loc-set-engine-lock='+target],check=True,timeout=12)
    if lock()!=target:
        raise RuntimeError('engine lock mismatch')

def count_sv(entries,extended=False):
    rec=struct.Struct('<IIHBIBfff'+('B' if extended else ''))
    if not entries or len(entries)!=1+entries[0]*rec.size:
        return 0,0,0
    sats=list(rec.iter_unpack(entries[1:]))
    active=[s for s in sats if s[0]&8 and s[4]==3]
    cn=[s[8] for s in active if s[0]&128 and 0<s[8]<100]
    return len(sats),len(active),int(max(cn,default=0))

def valid_nmea(data):
    line=data.strip().rstrip(b'\0').strip()
    if not line.startswith(b'$') or line.count(b'*')!=1: return None,None
    body,check=line[1:].split(b'*')
    cs=0
    for c in body: cs^=c
    if check.upper()!=b'%02X'%cs:return None,None
    f=body.split(b',')
    name=f[0][-3:]
    if not re.fullmatch(b'[A-Z]{3}',name):return None,None
    if name==b'GGA' and len(f)>=10 and f[6] in (b'1',b'2',b'4',b'5') and f[2] and f[4] and f[7].isdigit():
        return 'GGA',int(f[7])
    if name==b'RMC' and len(f)>6 and f[2]==b'A' and f[3] and f[5]:
        return 'RMC',True
    return name.decode('ascii'),None

def run(sec):
    peer=discover(0)
    c=Loc(peer)
    before=lock()
    if before not in ('all','mt'): raise RuntimeError('unexpected engine policy')
    sid=number(1,'<B',97)
    changed=started=False
    stats=collections.Counter()
    t0=time.monotonic()
    nextreport=t0+10
    try:
        register(c,True)
        print('Register AFW success',before)
        if before=='all':
            changed=True
            switch('mt')
        started=True
        c.command(0x22,sid+number(16,'<I',1)+number(17,'<I',3)+number(18,'<I',1)+number(19,'<I',1000)+tlv(0x1a,struct.pack('<II',1,0)),False)
        print('Start success')
        t0=time.monotonic()
        while time.monotonic()-t0<sec:
            if time.monotonic()>=nextreport:
                print(round(time.monotonic()-t0),dict(stats))
                nextreport+=20
            try: packet,addr=c.sock.recvfrom(65535)
            except socket.timeout:continue
            if addr!=peer or len(packet)<7:continue
            kind,txn,msg,size=struct.unpack_from('<BHHH',packet)
            if kind!=4 or len(packet)!=7+size:continue
            f=unpack_tlvs(packet[7:])
            label = 'msg-%02x'%msg
            if not stats[label]: print('type',label,'tags',[(hex(k),len(v)) for k,v in f.items()])
            stats[label]+=1
            if msg==0x24 and f.get(2)==bytes([97]):
                status=int.from_bytes(f[1],'little')
                stats['pos%d'%status]+=1
                if status==0 and 16 in f and 17 in f:
                    lat,lon=[struct.unpack('<d',f[k])[0] for k in (16,17)]
                    if abs(lat)<=90 and abs(lon)<=180 and (lat or lon):
                        stats['valid']+=1
                        if 18 in f:stats['last_uncertainty_m']=round(struct.unpack('<f',f[18])[0],1)
                        stats['technology']=int.from_bytes(f.get(0x1e,b'\0'),'little')
                        if stats['valid']==1:stats['ttff']=round(time.monotonic()-t0,2)
            if msg==0x25:
                n,active,cn=count_sv(f.get(17,f.get(16)),17 in f)
                stats['sv_reports']+=1
                for key,value in zip(('max_listed','max_track','max_cn'),(n,active,cn)):
                    stats[key]=max(stats[key],value)
            if msg==0x26:
                typ,val=valid_nmea(f.get(1,b''))
                stats[typ or 'other']+=1
                if val:
                    stats['valid_'+typ]+=1
                    if typ=='GGA':stats['max_used']=max(stats['max_used'],val)
            if min(stats['valid'],stats['valid_GGA'],stats['valid_RMC'])>=5:
                break
    finally:
        for sig in (signal.SIGTERM,signal.SIGHUP,signal.SIGINT):signal.signal(sig,signal.SIG_IGN)
        try:
            if started:c.command(0x23,sid,False)
        finally:
            c.sock.close()
            if changed:switch(before)
        print('Stopped; restored',lock(),'seconds', round(time.monotonic()-t0,2),dict(stats))

def cancel(*args):raise KeyboardInterrupt

if __name__=='__main__':
    for sig in (signal.SIGTERM,signal.SIGHUP):signal.signal(sig,cancel)
    run(max(1,min(int(sys.argv[1]),300)))
