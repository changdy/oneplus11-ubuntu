import collections
import importlib.machinery
import importlib.util
import signal
import socket
import struct
import sys
import time

loader = importlib.machinery.SourceFileLoader("gps", "/usr/lib/salami/gnss")
spec = importlib.util.spec_from_loader(loader.name, loader)
gps = importlib.util.module_from_spec(spec)
loader.exec_module(gps)

class Monitor(gps.Loc):
    def register(self, mask):
        super().register(mask | 0x40000000000)
    def request(self,message,data=b'',wait_indication=True):
        if message==0x22:
            data+=gps.field(0x1a,'II',1,0)
        return super().request(message,data,wait_indication)
    def receive(self, timeout):
        p = super().receive(timeout)
        if not p or p[0] != 4:
            return p
        f = p[3]
        if p[2] == 0xce:
            rf.append([gps.value(f,2,'i'),gps.value(f,23,'i'),
                       *struct.unpack('<HHi',f.get(16,bytes(8))),*struct.unpack('<HHi',f.get(24,bytes(8)))])
        if p[2] == 0x25 and (17 in f or 16 in f):
            data=f.get(17,f.get(16))
            fmt=struct.Struct('<IIHBIBfff'+('B' if 17 in f else ''))
            sig=f.get(18,b'\0')
            bands=[0]*data[0] if sig[0]!=data[0] else struct.unpack_from('<'+'Q'*sig[0],sig,1)
            systems=collections.Counter()
            tracked=collections.Counter()
            unique=set()
            for row,band in zip(fmt.iter_unpack(data[1:]),bands):
                m,sysid,svid,h,status,info,el,az,cn=row[:9]
                t=status if m&8 else 0
                x=sysid if m&1 else 0
                systems[x]+=1
                if t==3:
                    tracked[x]+=1
                    if m & 3 == 3: unique.add((sysid,svid))
                    trbands[hex(band)]+=1
                if m&128 and cn>0:
                    hascn[t]+=1
                if m&16 and info&1:
                    eph[t]+=1
            global peaks, trackedpeaks
            samples[len(unique)]+=1
            peaks |= systems
            trackedpeaks |= tracked
        if p[2] == 0x24:
            reports[gps.value(f,1,'I')]+=1
            source[gps.value(f,0x29,'I')]+=1
            if 0x28 in f: unc.append(round(gps.value(f,0x28,'f'),2))
        return p

peaks,trackedpeaks,hascn,eph,trbands,reports=[collections.Counter() for _ in range(6)]
source=collections.Counter()
unc=[]
samples=collections.Counter()
rf=[]
for sig in (signal.SIGINT,signal.SIGTERM,signal.SIGHUP):
    signal.signal(sig,gps.terminate)
with socket.socket(socket.AF_UNIX,socket.SOCK_DGRAM) as guard:
    guard.bind('\0salami-qmi-loc-v2')
    c=Monitor()
    try:
        ret=gps.session(c,80)
    finally:
        c.sock.close()
print('simultaneous_unique_tracks_histogram',dict(samples))
print('time_source',dict(source),'uncertainty_ms(first,min,max,last)',(unc[0],min(unc),max(unc),unc[-1]) if unc else None)
print('max_lists',dict(peaks),'max_tracks',dict(trackedpeaks),'tracked_bands',dict(trbands),'cn_by_status',dict(hascn),'eph_by_status',dict(eph),'reports',dict(reports))
print('rf_reports',len(rf),'fields min/max',[(min(a),max(a)) for a in zip(*rf)])
sys.exit(ret)
