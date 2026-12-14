import os, datetime, time, subprocess as sp, signal, sys, hashlib, base64, tempfile
from pathlib import Path as P
def log(*a):
    try: print(datetime.datetime.now().isoformat(timespec="milliseconds"), *a, flush=True)
    except (OSError,BrokenPipeError): pass
def need(c,msg):
    if not c: raise RuntimeError(msg)
def get(p):
    return p.read_text().strip()
g=P('/sys/kernel/config/usb_gadget/salami')
k='a600000.usb'
u=P('/sys/class/udc')/k
role=P('/sys/class/usb_role/a600000.usb-role-switch/role')
online=P('/sys/class/power_supply/qcom-battmgr-usb/online')
n=P('/sys/class/net/usb0')
d=P('/sys/kernel/debug/usb/a600000.usb')
m=P('/sys/module/phb110_usb_trial')
limit=g/'max_speed'
bind=g/'UDC'
p=P('/sys/kernel/debug/regmap/0-07')
orig='0008010103030005'
stock='000c010604020006'
def reg(addr, count):
    fd=os.open(p/'registers',os.O_RDONLY)
    try: s=os.pread(fd,count*9,addr*9).decode().splitlines()
    finally: os.close(fd)
    need(len(s)==count and all(x.startswith(f'{addr+i:04x}: ') for i,x in enumerate(s)),'register labels')
    return ''.join(x[-2:] for x in s)
def regs():return reg(0xfd50,8)
def info():
    return tuple(get(x) if x.exists() else '-' for x in (u/'state',u/'current_speed',n/'carrier',n/'carrier_changes',role,d/'link_state'))
def show(label):
    log(label,'max',get(limit),'trial',m.exists(),'fd50-57',regs(),*info())
    log(label,[s for s in get(d/'regdump').splitlines() if s.split(' ')[0] in ('DSTS','DCTL','DCFG','DALEPENA','GEVNTCOUNT(0)','DEPCMD(0)','DEPCMD(1)')])
def is_device():
    return get(role)=='device' and get(online)=='1' and '[sink]' in get(P('/sys/class/typec/port0/power_role'))
def detached():
    need(get(bind) in (k,''),'unknown UDC')
    if get(bind):
        bind.write_text('\n')
        time.sleep(1.3)
    need(not get(bind),'unbind failed')
def waitlink(speed,seconds,hold):
    stop=time.monotonic()+seconds
    last=None; good=None
    while time.monotonic()<stop:
        now=info()
        if now!=last:
            log(*now)
            last=now
        if now[:3]==('configured',speed,'1') and now[4]=='device':
            if good is None: good=time.monotonic()
            if time.monotonic()-good>=hold: return True
        else: good=None
        time.sleep(.15)
    return False
def change(tuned,fast,label):
    log(label,'begin')
    detached()
    if m.exists() and not tuned:
        sp.run(['/usr/sbin/rmmod','phb110_usb_trial'],check=True,timeout=12)
        log('rmmod',regs())
    if not tuned:
        need(not m.exists() and regs()==orig,'original readback failed')
    if tuned and not m.exists():
        need(is_device() and regs()==orig and get(d/'mode')=='device','before insmod')
        need(reg(0xfde8,1)==reg(0xfded,1)=='00' and reg(0xfd08,1)==reg(0xfd46,1)=='80','phy status')
        sp.run(['/usr/sbin/insmod',str(path)],check=True,timeout=12)
        log('insmod returned',regs())
    need(m.exists()==tuned and regs()==(stock if tuned else orig),'tuning mismatch')
    need(is_device(),'USB role changed')
    lim='super-speed-plus' if fast else 'full-speed'
    limit.write_text(lim+'\n')
    need(get(limit)==lim,'speed readback')
    bind.write_text(k+'\n')
    need(get(bind)==k,'bind failed')
    time.sleep(0.5)
    if info()[0]=='not attached' and 'DCTL = 0x00f00000' in get(d/'regdump') and 'DALEPENA = 0x00000000' in get(d/'regdump') and is_device():
        log('stale flag after timeout, resuming once')
        detached()
        bind.write_text(k+'\n')
    ok=waitlink('high-speed' if fast else 'full-speed',10,4)
    show(label)
    need(regs()==(stock if tuned else orig),'changed after bind')
    log(label,'ENUM_OK' if ok else 'ENUM_FAILED')
    return ok
def fallback():
    log('fallback: restoring initial full-speed')
    try:
        ok=change(False,False,'rollback')
        if not ok and is_device() and info()[0]=='not attached':
            log('one stale-state cleanup')
            ok=change(False,False,'rollback2')
        need(ok,'full-speed not configured')
    finally:
        if not get(bind):
            limit.write_text('full-speed\n')
            bind.write_text(k+'\n')
need(hashlib.sha256(P('/sys/kernel/notes').read_bytes()).hexdigest()=='27ffc4426d6d835b1b5eefed88942f827b15e3239f1eb6652fc42dd916d14395','wrong kernel')
need(b'oneplus,salami' in P('/proc/device-tree/compatible').read_bytes().split(b'\0'),'board')
need(get(p/'range')=='0-ffff','regmap')
need(P('/sys/bus/spmi/devices/0-07/of_node/phy@fd00/compatible').read_bytes()==b'qcom,pm8550b-eusb2-repeater\0','wrong phy')
need(get(bind)==k and get(g/'idVendor')=='0x1d6b' and get(g/'idProduct')=='0x0104' and [x.name for x in (g/'functions').iterdir()]==['ncm.usb0'],'wrong gadget')
need(is_device() and get(d/'mode')=='device' and get(n/'ifindex')=='2','unexpected device')
need(sp.check_output(['findmnt','-n','-o','FSTYPE','/run']).strip()==b'tmpfs','no tmpfs')
need(not b'192.168.77.2:' in sp.check_output(['ss','-Hnt','state','established']),'USB in use')
need(hashlib.sha256(module).hexdigest()=='4fddbb3d4ea83058a8662527e1c230701e0d7846ce9f578d5d21a0b12b25865d','wrong module')
need(m.exists() and regs()==stock and get(limit)=='super-speed-plus' and info()[:3]==('configured','high-speed','1'),'expected tuned high-speed')
signal.signal(signal.SIGHUP,signal.SIG_IGN)
show('initial')
with tempfile.TemporaryDirectory(dir='/run',prefix='phb110-usb-') as tmp:
    path=P(tmp)/'phb110_usb_trial.ko'
    path.write_bytes(module)
    need(path.read_bytes()==module,'module readback')
    keep=False
    try:
        need(change(False,False,'baseline-fs'),'full speed baseline failed')
        a=change(False,True,'A2-original')
        need(is_device(),'USB disconnected')
        need(change(False,False,'control-fs'),'full speed control failed')
        b=change(True,True,'B2-stock')
        log('RESULT','A2',a,'B2',b)
        keep=b
    finally:
        if not keep: fallback()
    show('final')
