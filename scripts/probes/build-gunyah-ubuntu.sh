#!/usr/bin/env bash
# Build a temporary full-Ubuntu boot image that dynamically forwards /hypervisor from stock DTB.
# Keeps guard.cpio untouched and recomputes runtime.sha256 for the new kernel.notes. Never accesses the phone.
set -euo pipefail
umask 077
unset PYTHONOPTIMIZE
link_kernel() (
    stage=$w/$1
    mkdir "$stage"; cd "$stage"
    mkdir scripts
    for item in "$w"/*/; do [[ $item == "$stage/" || $item == "$w/scripts/" || $item == "$w"/stage*/ ]] || ln -s "$item" .; done
    ln -s "$w"/{.builtin-dtbs.o,.vmlinux.export.o,vmlinux.a} .
    gcc -O2 -I/baseline/scripts/include /baseline/scripts/kallsyms.c -o scripts/kallsyms
    gcc -O2 -I/baseline/scripts/include -I/baseline/tools/include /baseline/scripts/{sorttable,elf-parse}.c -lpthread -o scripts/sorttable
    export KBUILD_VMLINUX_LIBS=./drivers/firmware/efi/libstub/lib.a KBUILD_LDS=arch/arm64/kernel/vmlinux.lds
    export srctree=/baseline objtree=. SRCARCH=arm64 NM=aarch64-linux-gnu-nm CC=aarch64-linux-gnu-gcc MAKE=true CONFIG_SHELL=/bin/bash
    bash /baseline/scripts/link-vmlinux.sh aarch64-linux-gnu-ld "-EL -maarch64elf -z noexecstack --no-warn-rwx-segments" "--no-undefined -X --pic-veneer -shared -Bsymbolic -z notext --no-apply-dynamic-relocs --fix-cortex-a53-843419 --build-id=sha1 --orphan-handling=warn" vmlinux.unstripped
    aarch64-linux-gnu-objcopy --set-section-flags .modinfo=noload vmlinux.unstripped vmlinux
    aarch64-linux-gnu-objcopy --remove-section=.modinfo -w --strip-unneeded-symbol='__mod_device_table__*' vmlinux
    aarch64-linux-gnu-objcopy -O binary -R .note -R .note.gnu.build-id -R .comment -S vmlinux Image
    sha256sum Image "$obj"/arch/arm64/boot/Image
)
repo=$PWD
id=${1:?new-output-id}
[[ $id =~ ^gh-ubuntu-[a-zA-Z0-9-]+$ ]]
d=$repo/build/$id
mkdir "$d"
base=/opt/salami-build
k=$base/unified-psi-20261225-r2/k1
obj=$k/kernel-build-upper
v=$base/unified-20261225-v2/k1/kernel-build-upper
export ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-
w=/opt/salami-build/$id
mkdir -m700 "$w"
cd "$w"
cp -as "$v"/. ./
cp -asf "$obj"/. ./
set -- stage2
link_kernel "$1"
set -- cc3
cd "$w"
mkdir "$1"
patch --fuzz=0 -o "$1/fdt-handoff.c" /baseline/arch/arm64/kernel/fdt-handoff.c "$repo/scripts/probes/gunyah-handoff-forward.patch"
h=$(echo "$k"/../m1/headers-root/usr/src/linux-headers-*)
python3 - "$1" "$h" <<'PY'
import subprocess,sys,shlex,pathlib
p=pathlib.Path
folder=sys.argv[1]
args=shlex.split(p('arch/arm64/kernel/.fdt-handoff.o.cmd').read_text().splitlines()[0].split(' := ')[1].replace('/opt/salami-build/phosh-hardened-mdss-icc-modclk-20261210/work/kernel','/baseline'))
assert args[0]=='aarch64-linux-gnu-gcc'
args.insert(args.index('-I/baseline/include'),'-I'+sys.argv[2]+'/arch/arm64/include/generated')
args.insert(args.index('-I/baseline/include/uapi'),'-I'+sys.argv[2]+'/arch/arm64/include/generated/uapi')
args.insert(args.index('-I/baseline/include/uapi'),'-I'+sys.argv[2]+'/include/generated/uapi')
args.insert(args.index('-I/baseline/include/uapi'),'-I'+sys.argv[2]+'/include')
args[1]='-Wp,-MMD,'+folder+'/dep.d'
for name in ('control','probe'):
    args[-2]=folder+'/'+name+'.o'
    if name=='probe': args[-1]=folder+'/fdt-handoff.c'
    if subprocess.call(args): sys.exit(1)
    subprocess.run(['aarch64-linux-gnu-objcopy','--strip-debug',args[-2],folder+'/'+name+'.stripped'],check=True)
subprocess.run(['aarch64-linux-gnu-objcopy','--strip-debug','arch/arm64/kernel/fdt-handoff.o',folder+'/orig.stripped'],check=True)
assert p(folder+'/orig.stripped').read_bytes()==p(folder+'/control.stripped').read_bytes()
PY
test -L "$w/arch/arm64/kernel/fdt-handoff.o"
ln -sfn "$w/cc3/probe.o" "$w/arch/arm64/kernel/fdt-handoff.o"
# Keep archived guard.cpio (usr/initramfs_data.o) completely untouched!
cd "$w"
set -- stage3
link_kernel "$1"
cd "$w/stage3"
aarch64-linux-gnu-objcopy --dump-section .notes=kernel.notes vmlinux notes-copy
sha256sum kernel.notes
grep -aFq qcom,gunyah-hypervisor Image
gzip -dc "$obj/usr/initramfs_inc_data" | cmp - "$k/guard.cpio"

# Recompute runtime.sha256 from etc/usb-voice.tar inside guard.cpio (with self-check against unified-psi).
recompute_runtime() (
    local notes_hex=$1
    local out_file=$2
    local tmp
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    cpio -i --to-stdout etc/usb-voice.tar < "$k/guard.cpio" 2>/dev/null | tar -xf - -C "$tmp"
    cd "$tmp"
    sed -i "s/@KERNEL@/$notes_hex/g" voice/stock.sha256 voice-uplink/uplink.py
    stock=$(sha256sum voice/stock.sha256)
    sed -i "s/@STOCK@/${stock%% *}/g" voice/files.sha256
    while IFS= read -r path; do
        sha256sum "$path"
    done < paths > "$out_file"
)
orig_notes=$(sha256sum "$k/kernel.notes" | awk '{print $1}')
recompute_runtime "$orig_notes" "$w/selfcheck.runtime.sha256"
cmp "$w/selfcheck.runtime.sha256" "$k/combined/runtime.sha256"
echo "SELFCHECK_RUNTIME_OK"
new_notes=$(sha256sum kernel.notes | awk '{print $1}')
recompute_runtime "$new_notes" "$w/new.runtime.sha256"
sha256sum "$w/new.runtime.sha256"

python3 - "$repo" "$obj" "$d" "$w/new.runtime.sha256" <<'PY'
from pathlib import Path as P
import sys,runpy,hashlib,struct
repo,obj,d,rt_path=map(P,sys.argv[1:])
pair=runpy.run_path(str(repo/'scripts/peripherals/phb110-voice-pair.py'))
sha=lambda b:hashlib.sha256(b).hexdigest()
k=obj.parent
boot=(k/'guard-trial/boot.img').read_bytes()
assert sha(boot)=='e079aeade40a898312fea88c16f0093fb735c62ab7d19bfa77811247c3e5fab0'
old=(obj/'arch/arm64/boot/Image').read_bytes()
control=P('../stage2/Image').read_bytes()
i=old.index((k/'kernel.notes').read_bytes())+16
assert old[:i]==control[:i] and old[i+20:]==control[i+20:]
assert old[i-16:i].endswith(b'GNU\0')
tree=(obj/'arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dtb').read_bytes()
runtime=rt_path.read_bytes()
def bind(image,symbols,notes,rt):
    a,b=pair['builtin'](image,symbols,tree)
    marker=pair['RESERVED'].encode()+b'\0'
    assert tree.count(marker)==1
    tag=(sha(notes)+' '+sha(rt)).encode()+b'\0'
    filled=tree.replace(marker,tag)
    raw=image[:a]+filled+image[b:]
    pair['builtin'](raw,symbols,filled)
    assert notes in raw
    return raw+filled,filled
orig,_=bind(old,obj/'System.map',(k/'kernel.notes').read_bytes(),(k/'combined/runtime.sha256').read_bytes())
data,dt=bind(P('Image').read_bytes(),P('System.map'),P('kernel.notes').read_bytes(),runtime)
assert len(data)<=len(orig)+4096*16
assert struct.unpack_from('<I',boot,8)[0]==len(orig)
assert boot[4096:4096+len(orig)]==orig
offset=struct.unpack_from('>Q',boot,len(boot)-44)[0]
assert offset==94380032 and boot[offset:offset+4]==b'AVB0' and not any(boot[offset+28:offset+32])
desc=offset+256
assert boot[desc+132:desc+136]==b'boot'
def digest(buf):
    h=hashlib.sha256(buf[desc+136:desc+152]);h.update(memoryview(buf)[:offset]);return h.digest()
assert digest(boot)==boot[desc+152:desc+184]
assert boot[:8]==b'ANDROID!' and struct.unpack_from('<I',boot,12)[0]==0
assert struct.unpack_from('<I',boot,40)[0]==4
footer=bytearray(boot[-64:])
assert footer[:4]==b'AVBf'
size=struct.unpack_from('>Q',footer,28)[0]
meta=bytearray(boot[offset:offset+size])
assert struct.unpack_from('>Q',meta,272)[0]==offset
out=bytearray(len(boot))
out[:4096]=boot[:4096]
struct.pack_into('<I',out,8,len(data))
out[4096:4096+len(data)]=data
offset=(4096+len(data)+4095)&~4095
assert offset+size+64<=len(out)
struct.pack_into('>Q',meta,272,offset)
struct.pack_into('>QQ',footer,12,offset,offset)
out[offset:offset+size]=meta
out[-64:]=footer
desc=offset+256
out[desc+152:desc+184]=digest(out)
assert out.count(dt)==2 and digest(out)==out[desc+152:desc+184]
assert len(out)==201326592
for name,blob in [('salami.dtb',dt),('kernel.notes',P('kernel.notes').read_bytes()),('runtime.sha256',runtime),('boot-gh-ubuntu-temp.img',out)]:
    (d/name).write_bytes(blob)
    print(name,sha(blob))
PY

set -o pipefail
cd "$repo"
python3 scripts/probes/test-gunyah-forward.py /baseline "$d/salami.dtb" scripts/probes/gunyah-handoff-forward.patch | tee "$d/qa.log"

cd "$d"
cp "$obj/.config" kernel.config
sha256sum boot-gh-ubuntu-temp.img salami.dtb kernel.notes runtime.sha256 kernel.config qa.log > SHA256SUMS
sha256sum -c SHA256SUMS
