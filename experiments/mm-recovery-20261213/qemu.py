from pathlib import Path
import sys,tempfile,os,re,io,shutil
os.umask(0o077)
d=Path(__file__).resolve().parent
lab=Path('/opt/salami-build/mm-recovery-20261213')
sys.path.insert(0,str(d.parent/'ufs-installed-qemu-20261212'))
import verify as v
case=sys.argv[1]
run_id=sys.argv[2]
assert re.fullmatch("verify[0-9]+",run_id)
assert __debug__ and re.fullmatch('mm[0-9]+',case) and lab.stat().st_mode&0o777==0o700
with tempfile.TemporaryDirectory(dir=lab) as tmp, (d/(run_id+'-qemu.log')).open('x') as report:
    scratch=Path(tmp)
    def note(s): print(s,file=report,flush=True);print(s,flush=True)
    img,dtb,info=v.boot_payload(d/case,candidate=True)
    assert v.digest(dtb)=='150f4551fe3f8f3118772d75a348bcd9d00a5c18d18afddc25448b40973524d7'
    note(info)
    kernel,cpio=v.extract_image(img,scratch,'trial')
    assert v.archive_member(cpio,'etc/build-id')==v.BUILD_ID
    layout=v.archive_member(cpio,'etc/ufs-layout')
    assert layout==(d/case/'ufs-layout').read_bytes()
    for mod in ('msm.ko','qcom-iris.ko'):
        assert v.archive_member(cpio,'etc/boot-'+mod)==(d.parent/'regression-20261212/pair-mdss-1/candidate'/mod).read_bytes()
    assert v.archive_member(cpio,'bin/userdata-root')==(d/case/'userdata-root.sh').read_bytes()
    blank=scratch/'empty'
    blank.touch()
    disks,alt,_=v.prepare_disks(scratch,layout,lab/'control.ext4',blank,io.StringIO())
    def run(name,maps,expect,ok):
        test=run_id+name
        note('START '+test)
        try: data=v.boot(kernel,maps,lab,test,290)
        finally:
            log=lab/(test+'.log')
            if log.exists():
                for line in log.read_text(errors='replace').splitlines():
                    if 'MMCHECK ' in line or 'UFS-TRIAL ' in line or 'REJECT ' in line:note(line.strip()[:240])
        v.verify_maps(maps,lab,test,positive=ok)
        shutil.copyfile(lab/(test+'.overlay-writes.json'),d/(test+'.overlay-writes.json'))
        assert expect in data
        if ok:
            assert 'MMCHECK finished' in data and 'MMCHECK check failed' not in data
            assert re.findall(r'UFS-TRIAL LUN ([0-5]) primary\+backup matched disk-ro=1',data)==list('012345')
        else:
            assert 'START Ubuntu' not in data
        note('PASS '+test+(' writes confined to virtual userdata' if ok else ' zero disk writes'))
    ov=v.overlays(scratch,case,disks)
    run('-cold',ov,'MM pair active, read-only module views from tmpfs, single Iris v3 stage',True)
    run('-restart',ov,'MM pair active, read-only module views from tmpfs, single Iris v3 stage',True)
    for reason,key in [('LUN 5 GPT mismatch','wrong-gpt'),('userdata filesystem','wrong-root')]:
        lun,other=alt[key]
        run('-'+key,v.overlays(scratch,key,{**disks,lun:other}),reason,False)
    wrong=scratch/'bad.ext4'
    v.run('cp','--sparse=always',lab/'control.ext4',wrong)
    v.run('debugfs','-w','-R','unlink /usr/local/lib/salami-iris-boot/identify',wrong)
    other=scratch/'other'
    other.mkdir()
    mismatch,_,_=v.prepare_disks(other,layout,wrong,blank,io.StringIO())
    run('-mismatch',v.overlays(scratch,'mismatch',mismatch),'REJECT MM boot inputs or installed Iris v3',False)
    note('PASS all 5 simulated cases')
