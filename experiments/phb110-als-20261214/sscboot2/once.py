import subprocess,time,hashlib,sys,re
from pathlib import Path
d = Path(__file__).resolve().parent
b = d.parent.parent
exe = b/'host/android/platform-tools/fastboot.exe'
img = d/'ssc-trial/boot.img'
enter = b/'black-screen-20261210/enter-fastboot-hardened.sh'
ref = (b/'antigravity-monitor-20261210/run-persistent-deploy.py').read_text(encoding='utf-8')
serial = re.search(r'(?m)^FASTBOOT_SERIAL\s*=\s*"([0-9A-Za-z]+)"',ref).group(1)
def check(x, why):
    if not x:
        raise RuntimeError(why)
def digest(p):
    with p.open('rb') as f: return hashlib.file_digest(f,"sha256").hexdigest()
def fb(*args,timeout=12, explicit=True):
    cmd = [str(exe)] + (["-s",serial] if explicit else []) + list(args)
    p = subprocess.run(cmd,timeout=timeout,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
    return p.returncode,p.stdout
def status():
    code,out=fb("devices",explicit=False)
    check(code==0,"fastboot inventory failed")
    return [line.split()[:2] for line in out.splitlines() if line.strip()]
def artifact():
    check(digest(img)=="b0560a026117c4fa21e50346398b9f4f014675667468a648be3c9e2588b46441","trial mismatch")
    check(digest(enter)=="67f39535e54e99a5d683c260f2be1a728fee48c3f9328ef84fd606cb32d3fc72","entry mismatch")
    check(digest(b/'repro-boot-20261213/boot.img')=="cf08fba56d73bfd83775a9b5024257a1fdabde0c12818faf3844eca1898d2071","original mismatch")
    check("QEMU non-Salami boot and UFS rejection passed" in (d.parent/'qemu-ssc-final.log').read_text(),"QEMU")
    check("boot: Successfully verified sha256 hash" in (img.parent/"evidence/avb.txt").read_text(),"AVB")
def main():
    if sys.argv[1:] == ['check']:
        artifact()
        check(not status(),"unexpected device in bootloader")
        check(not (d/'sent').exists(),"trial already attempted")
        check('8f372276' in (d/'relay.log').read_text(errors='replace'),"USB log missing")
        print("Trial, fallback, USB log, fastboot and bootloader entry verified")
        return
    check(sys.argv[1:]==['once'],"usage")
    end=time.monotonic()+90
    while time.monotonic()<end:
        if [serial, "fastboot"] in status(): break
        time.sleep(1)
    else:
        raise RuntimeError("Paired device not in fastboot")
    with (d/'fastboot.log').open("x") as f:
        def log(s):
            print(s.strip(),flush=True)
            print(s.strip(),file=f,flush=True)
        sent=False
        try:
            check(status()==[[serial,"fastboot"]],"Unexpected devices")
            for k,v in [('product','kalama'),('is-userspace','no'),('unlocked','yes'),('current-slot','a'),('slot-unbootable:a','no'),('slot-successful:a','yes')]:
                code,out=fb('getvar',k)
                log(out)
                check(code==0 and re.search(r"^"+re.escape(k)+r":\s*"+re.escape(v)+r"\s*$", out,re.M),k)
            artifact()
            check('Reboot parameter on logind: s "bootloader"' in (d/'entry.log').read_text(encoding='utf-8-sig',errors='replace'), 'entry not confirmed')
            with (d/'sent').open('x') as marker: print(time.time(),file=marker)
            sent=True
            log(time.strftime("%FT%T")+" attempt one temporary SSC boot")
            code,out=fb('boot',str(img),timeout=90)
            log(out)
            check(code==0 and 'OKAY' in out and 'Booting' in out,'boot not acknowledged')
        except Exception:
            if [serial,"fastboot"] in status() and (not sent or "FAILED" in out):
                log('Returning paired device to normal boot')
                log(fb('reboot')[1])
            raise
if __name__=='__main__': main()
