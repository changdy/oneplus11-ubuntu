"""Isolate register-vs-data release order in the D and G callbacks on a host.
No phone, no kernel build, no writes to the source trees or machine images.
"""
import difflib
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile

if not __debug__:
    raise RuntimeError("enable assertions")
kernel, obj, *built = map(Path, sys.argv[1:])
assert len(built) <= 1
lab = runpy.run_path(str(Path(__file__).with_name('test-phb110-lab.py')))
fn = lab['fn']
msm = obj / 'modules-kernel-upper/drivers/gpu/drm/msm'
assert (obj / 'lab-D/boot.img').is_file()
voter = (obj / 'image-kernel-upper/drivers/interconnect/qcom/bcm-voter.c').read_text()
assert 'mm0_runtime_min' not in voter and 'mm0_test_used' not in voter
original = (msm / 'msm_mdss.c').read_text()
disable = fn(original, 'msm_mdss_disable')
path = 'drivers/gpu/drm/msm/msm_mdss.c'
patch = Path(__file__).resolve().parents[2] / 'patches/salami-mdss-reg-first.patch'
with tempfile.TemporaryDirectory() as tmp:
    target = Path(tmp) / path
    target.parent.mkdir(parents=True)
    target.write_text(original)
    subprocess.run(['git', 'apply', '--whitespace=error', patch], cwd=tmp, check=True)
    trial = target.read_text()
if built:
    assert (built[0] / 'lab-G/boot.img').is_file()
    assert trial == (built[0] / 'modules-kernel-upper' / path).read_text()
    assert (msm / 'msm_drv.h').read_bytes() == (built[0] / 'modules-kernel-upper' / path).with_name('msm_drv.h').read_bytes()
assert original.count(disable) == 1 and trial != original
assert fn(trial, 'msm_mdss_enable') == fn(original, 'msm_mdss_enable')
changed = ''.join(difflib.unified_diff(original.splitlines(True), trial.splitlines(True),
                                      fromfile='a/'+path, tofile='b/'+path))
print(changed, flush=True)
mock = lab['MDSS_MOCK'].replace('#define of_machine_is_compatible(x)',
    'static int events[8], nevents, board=1;\n#define of_machine_is_compatible(x) board &&')
mock = mock.replace('clock_off++;', 'assert(nevents<8); events[nevents++]=0; clock_off++;')
mock = mock.replace('withdrawals++;', 'assert(nevents<8); events[nevents++]=p; withdrawals++;')
mock = mock.replace('p==fail_release ?', '(p==fail_release || fail_release==4) ?')
extras = r"""
int main(void) {
    int n=0;
    for(board=0;board<=1;board++)
    for(int ready=0;ready<=1;ready++)
    for(int paths=1;paths<=2;paths++)
    for(int reg=0;reg<=1;reg++)
    for(int fail=0;fail<=4;fail++){
        struct device d={0};
        struct msm_mdss m={.dev=&d,.num_mdp_paths=paths,.kms_ready=ready,
                           .mdp_path={1,3},.reg_bus_path=reg?2:0};
        d.data=&m;
        fail_release=fail;
        nevents=clock_off=withdrawals=warnings=0;
        assert(mdss_runtime_suspend(&d)==0);
        assert(clock_off==1 && withdrawals==paths+reg && nevents==1+paths+reg);
        int first = IS_TRIAL && board && ready && reg;
        int i=0;
        assert(events[i++]==0);
        if (first) assert(events[i++]==2);
        assert(events[i++]==1);
        if (paths==2) assert(events[i++]==3);
        if (!first && reg) assert(events[i++]==2);
        int err = fail==1 || (fail==2 && reg) || (fail==3 && paths==2) || fail==4;
        assert(warnings==(board && err));
        n++;
    }
    printf("PASS %d suspend order cases, trial=%d, optional register path, two data paths, non-Salami and errors\n",n,IS_TRIAL);
}
"""
with tempfile.TemporaryDirectory() as tmp:
    td = Path(tmp)
    base = td / 'modules-kernel-upper/drivers/gpu/drm/msm'
    base.mkdir(parents=True)
    (base / 'msm_drv.h').write_bytes((msm / 'msm_drv.h').read_bytes())
    for idx, src in enumerate((original, trial)):
        (base / 'msm_mdss.c').write_text(src)
        lab['test_mdss'](td, kernel, td, 'DG'[idx])
        code = '\n'.join((mock, fn((msm / 'msm_drv.h').read_text(), 'msm_mdss_is_salami'),
                          fn(src,'msm_mdss_disable'), fn(src,'mdss_runtime_suspend'),
                          '#define IS_TRIAL '+str(idx), extras))
        lab['run'](td, 'order', code, 'DG'[idx])
