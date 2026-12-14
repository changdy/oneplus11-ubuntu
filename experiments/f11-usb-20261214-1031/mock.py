from pathlib import Path
import tempfile,subprocess,hashlib,shutil
top=Path.cwd()
base=top/'build/mm-lab-20261213/baseline-cf08fba5.img'
candidate=top/'build/f11-usb-20261214-1031/boot.img'
s=top/'build/f11-usb-20261214-1031'
policy=s/'phb110-mdss-idle.py'
sha=lambda path:hashlib.file_digest(path.open('rb'),'sha256').hexdigest()
old,new=sha(base),sha(candidate)
script=(s/'install-f11.sh.in').read_text()
assert old in script and new in script and sha(policy) in script
code=script[script.index('table_ok\nbefore_b='):]
preamble=script[script.index('digest(){'):script.index('dest=/usr')]
mock="""set -euo pipefail
node="$PWD/mock.a"
other="$PWD/mock.b"
disk="$PWD/disk"
parent="$PWD/part"
sys="$parent/a"
dest="$PWD/installed.py"
[[ -f $node && -f $other && -f $disk && -f $PWD/boot.img && ! -L $node ]] || exit 2
sync(){ :; }
blockdev(){
    [[ $2 = "$node" || $2 = "$disk" ]] || exit 90
    case "$1" in
    --setrw) echo 0 >"$2.ro";;
    --setro) echo 1 >"$2.ro";;
    --getro) cat "$2.ro";;
    --flushbufs) if [[ "$TESTCASE" = badread && ! -f once ]];then touch once; printf 'oops' >"$node"; fi;;
    *) exit 94;;
    esac
}
table_ok(){ [[ "$TESTCASE" != "gpt" || "$(digest "$node")" = "$old" ]]; }
"""
# Only dummy regular files participate. Omit hardware checks for this transaction test.
code=mock+preamble+code.replace('/usr/local/sbin/.phb110-f11.', '"$PWD"/.phb110-f11.')
assert '/dev/' not in code and '/sys/' not in code and '/usr/local/' not in code
assert 'of="$node"' in code
with tempfile.TemporaryDirectory(prefix='mock-F11-',dir='/opt/salami-build/f11-usb-20261214-1031') as t:
 t=Path(t)
 (t/'simulate.sh').write_text(code)
 for mode in ('success','badread','gpt','wrongold','sibling'):
    d=t/mode
    d.mkdir()
    for p in ('mock.a','mock.b','disk','mock.a.ro','disk.ro','part/a/partition','part/b/partition','part/b/ro'):
        (d/p).parent.mkdir(exist_ok=True,parents=True)
        (d/p).write_text('1')
    if mode=='sibling':(d/'part/b/ro').write_text('0')
    shutil.copyfile(policy,d/'idle.py')
    shutil.copyfile(candidate,d/'boot.img')
    if mode!='wrongold':shutil.copyfile(base,d/'mock.a')
    start=sha(d/'mock.a')
    if mode in ('success','gpt','badread'):
        subprocess.run(['bash',str(t/'simulate.sh'),'check'],cwd=d,text=True,capture_output=True,check=True,env={'TESTCASE':mode,'PATH':'/usr/bin:/bin'})
        assert sha(d/'mock.a')==old==sha(d/'baseline.img') and not (d/'installed.py').exists()
    output=subprocess.run(['bash',str(t/'simulate.sh'),'deploy-@ID@'],cwd=d,text=True,capture_output=True,env={'TESTCASE':mode,'PATH':'/usr/bin:/bin'})
    assert (output.returncode==0)==(mode=='success'),(mode,output.returncode,output.stderr[:200])
    assert sha(d/'mock.a')==(new if mode=='success' else start),mode
    assert (d/'mock.b').read_text()=='1' and (d/'disk').read_text()=='1'
    assert all((d/x).read_text().strip()=='1' for x in ('mock.a.ro','disk.ro'))
    if mode=='success':assert sha(d/'installed.py')==sha(policy)
    else: assert not (d/'installed.py').exists()
    if mode in ['badread','gpt']: assert 'Rollback verified' in output.stdout
    print('PASS mock',mode,flush=True)
