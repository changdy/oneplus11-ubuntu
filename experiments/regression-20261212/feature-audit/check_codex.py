"""Offline check of the successful Dec 10 MDSS handoff against the installed inventory and D."""
import hashlib, re, json, subprocess, tarfile
from pathlib import Path
from tempfile import TemporaryDirectory

out = Path(__file__).resolve().parent
b = out.parents[1]
black = b / "black-screen-20261210"
pairs = out.parent / "pair-mdss-1"
def check(value,message):
    if not value:
        raise RuntimeError(message)
def sha(data):
    return hashlib.sha256(data).hexdigest()
def package(directory):
    deb,=directory.glob("linux-image-*.deb")
    check(sha(deb.read_bytes()) in (directory/"SHA256SUMS").read_text(),str(deb))
    with subprocess.Popen(["dpkg-deb","--fsys-tarfile",deb],stdout=subprocess.PIPE) as process:
        with tarfile.open(fileobj=process.stdout,mode="r|") as tar:
            modules={m.name.rsplit('/',1)[1]:tar.extractfile(m).read() for m in tar if m.name.endswith(("/gpu/drm/msm/msm.ko","/panel/panel-samsung-amb670yf07-iris7.ko"))}
        for _ in iter(lambda:process.stdout.read(1024*1024),b''): pass
        check(process.wait()==0,"dpkg-deb failed")
    check(len(modules)==2,"missing panel or MSM")
    for f,data in modules.items():
        if (directory/f).is_file():
            check(data==(directory/f).read_bytes(),str(directory/f))
    return modules
def probe(data):
    with TemporaryDirectory() as tmp:
        path=Path(tmp)/'msm.ko'
        path.write_bytes(data)
        result=subprocess.check_output(['aarch64-linux-gnu-objdump','-dr','--disassemble=mdss_probe',path],text=True)
    start=int(re.search(r'^([0-9a-f]+) <mdss_probe>:',result,re.M)[1],16)
    ins=[code for addr,code in re.findall(r'^\s*([0-9a-f]+):\s+([0-9a-f]{8})\s',result,re.M) if int(addr,16)>=start]
    calls=[(int(addr,16)-start,target) for addr,target in re.findall(r'^\s*([0-9a-f]+):\s+R_AARCH64_CALL26\s+(\S+)',result,re.M) if int(addr,16)>=start]
    selected=[(offset,name) for offset,name in calls if name in ('pm_runtime_enable','__pm_runtime_resume','of_platform_populate')]
    check([name for offset,name in selected if name!='__pm_runtime_resume']==['pm_runtime_enable','of_platform_populate'],"unexpected mdss_probe")
    return ins,calls,selected
ag=package(b/"antigravity-monitor-20261210/persistent-boot")
variants={key:package(black/('artifacts-wqhd-'+key)) for key in ('stock-startup','late-hold','smmu-startup','mdss-startup')}
panel='panel-samsung-amb670yf07-iris7.ko'
check(len({sha(v[panel]) for v in variants.values()})==1,"different DCS readback panel")
check(variants['stock-startup']==variants['mdss-startup'],"combined & MDSS-only display modules differ")
orig=ag['msm.ko']
working=variants['mdss-startup']['msm.ko']
check(variants['smmu-startup']['msm.ko']==orig,"SMMU-only trial changed MDSS")
candidate=(pairs/'candidate/msm.ko').read_bytes()
check((pairs/'reference/msm.ko').read_bytes()==working,"reference mismatch")
inventory={k.split('\t')[0]:k.split('\t')[-1] for k in (out/'fresh.tsv').read_text().splitlines()}
def installed(suffix):
    item,=[v for k,v in inventory.items() if k.endswith('/'+suffix)]
    return item
check(installed('msm.ko')==sha(working),"installed MDSS mismatch")
check(installed(panel)==sha(ag[panel]),"installed panel mismatch")
with TemporaryDirectory() as tmp:
    path=Path(tmp)/"msm.ko"
    path.write_bytes(working)
    ident=subprocess.check_output(["aarch64-linux-gnu-readelf","-n",path],text=True)
    note=re.search(r"Build ID: ([0-9a-f]{40})",ident)[1]
live=(out/"identity.log").read_text()
old=(black/"mdss-installed-reboot-health.log").read_text()
check("loaded msm "+note in live and "loaded msm Build ID="+note in old,"booted module ID")
check("panel="+sha(working) in live and "kernel=stock" in live,"live module or kernel")
print("PASS loaded MDSS Build ID on Dec 10 and Dec 12",note)

check(installed('salami-mdss-hold') in (black/'wqhd-mdss-startup-service-inventory.log').read_text(),"hold program changed")
check("etc/systemd/system/graphical.target.wants/salami-mdss-hold.service" in inventory,"hold not enabled")
print('PASS same diagnostic panel across the four WQHD trials. Stock panel, working MDSS module and hold helper verified in the Dec 12 inventory.')
results={}
for key,mod in [('antigravity-4',orig),*[(k,v['msm.ko']) for k,v in variants.items()],('D',candidate)]:
    ins,calls,select=probe(mod)
    print(key,sha(mod)[:12],len(ins),'instructions',len(calls),'calls',*(hex(i)+'/'+name for i,name in select))
    results[key]=(ins,calls,select)
check(results['mdss-startup'][2]==[(0x1d4,'pm_runtime_enable'),(0x1f8,'of_platform_populate')],"early MDSS wake")
check(results['D'][2]==results['mdss-startup'][2],"D introduced early wake")
check(results['D'][1]==results['mdss-startup'][1],"D changed MDSS probe calls")
check(len(results["D"][0])==205 and len(results["D"][1])==27,"probe size or call count")
check(results["D"][0]==results["mdss-startup"][0],"D probe differs")
check(results["late-hold"][2]==results["mdss-startup"][2],"late-hold order")
print("PASS D preserves MDSS probe call order. Instruction words equal:",results['D'][0]==results['mdss-startup'][0])
for key in ('mm-pair-d','mm-pair-d-iris','mm-pair-d-nocontainer'):
    d=b/'rpmh-boot-pack-20261212'/(key+'-artifacts')
    check(sha(candidate)+'  candidate/msm.ko' in (d/'module-pair.sha256').read_text(),"unmatched "+key)
for mode in ('stock-startup','mdss-startup'):
    s=(black/('wqhd-'+mode+'-wake-acceptance.log')).read_text()
    check(s.count('panel_power_mode=0x9f')==s.count('panel_model_id=0xa70701')==2 and 'display_state=On' in s,mode)
night=json.loads((black/'overnight-20261210-2334/audit-0800.json').read_text())
check(len(night['boots'])==3 and sum(v['event']=='normal reboot requested' for v in night['reboot_history'])==2,"reboots")
check(night['wake_verdicts']=={'pass':22} and len(night['wake_tests'])==22 and all(w['verdict']=='pass' for w in night['wake_tests']),"wakes")
check(all(len(set(v['display_fault_irqs_first_max_last']))==1 for v in night['boots'].values()),"new fault")
print('PASS D and both controls pin the checked display driver. Archived Dec 10 results verified, two DCS pairs per positive trial, two overnight reboots and 22 wakes.')
