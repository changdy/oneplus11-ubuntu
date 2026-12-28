#!/usr/bin/env bash
# Build an offline PHB110 unified boot image with Android Binder IPC + BinderFS
# built into the verified unified-psi Linux 7.3.5 kernel.
# Keeps guard.cpio untouched, preserves module ABI, recomputes runtime.sha256,
# and packages an AVB v4 boot.img. Never accesses the phone.
set -euo pipefail
umask 077
unset PYTHONOPTIMIZE

if [[ $EUID != 0 ]]; then
    echo "Run as root inside SalamiBuild-Ubuntu (via scripts/probes/with-phb110-gcc.sh)." >&2
    exit 2
fi

link_kernel() (
    stage=$w/$1
    custom_objs=${2:-}
    mkdir -p "$stage"
    cd "$stage"
    mkdir -p scripts
    for item in "$w"/*/; do
        [[ $item == "$stage/" || $item == "$w/scripts/" || $item == "$w"/stage*/ || $item == "$w"/binder-*/ ]] || ln -sfn "$item" .
    done
    if [[ -n $custom_objs ]]; then
        aarch64-linux-gnu-ar cDPrST vmlinux.a $(cat "$custom_objs")
        # Verify thin archive resolves cleanly from inside stage3 and uses our fresh objects.
        ar_members=$(aarch64-linux-gnu-ar t vmlinux.a)
        grep -Fxq "../kernel/configs.o" <<< "$ar_members"
        for name in binder binder_alloc binder_netlink binderfs; do
            grep -Fxq "../drivers/android/${name}.o" <<< "$ar_members"
        done
    else
        ln -sfn "$w/vmlinux.a" .
    fi
    ln -sfn "$w"/{.builtin-dtbs.o,.vmlinux.export.o} .
    gcc -O2 -I/baseline/scripts/include /baseline/scripts/kallsyms.c -o scripts/kallsyms
    gcc -O2 -I/baseline/scripts/include -I/baseline/tools/include /baseline/scripts/{sorttable,elf-parse}.c -lpthread -o scripts/sorttable
    export KBUILD_VMLINUX_LIBS=./drivers/firmware/efi/libstub/lib.a KBUILD_LDS=arch/arm64/kernel/vmlinux.lds
    export srctree=/baseline objtree=. SRCARCH=arm64 NM=aarch64-linux-gnu-nm CC=aarch64-linux-gnu-gcc MAKE=true CONFIG_SHELL=/bin/bash
    bash /baseline/scripts/link-vmlinux.sh aarch64-linux-gnu-ld \
        "-EL -maarch64elf -z noexecstack --no-warn-rwx-segments" \
        "--no-undefined -X --pic-veneer -shared -Bsymbolic -z notext --no-apply-dynamic-relocs --fix-cortex-a53-843419 --build-id=sha1 --orphan-handling=warn" \
        vmlinux.unstripped
    aarch64-linux-gnu-objcopy --set-section-flags .modinfo=noload vmlinux.unstripped vmlinux
    aarch64-linux-gnu-objcopy --remove-section=.modinfo -w --strip-unneeded-symbol='__mod_device_table__*' vmlinux
    aarch64-linux-gnu-objcopy -O binary -R .note -R .note.gnu.build-id -R .comment -S vmlinux Image
    sha256sum Image "$obj"/arch/arm64/boot/Image
)

repo=$(cd "$(dirname "$0")/../.." && pwd)
id=${1:?Usage: $0 unified-binder-NAME}
[[ $id =~ ^unified-binder-[a-zA-Z0-9-]+$ ]] || { echo "Invalid id: $id" >&2; exit 2; }

d=$repo/build/$id
base=/opt/salami-build
k=$base/unified-psi-20261225-r2/k1
obj=$k/kernel-build-upper
v=$base/unified-20261225-v2/k1/kernel-build-upper
h=$(echo "$k"/../m1/headers-root/usr/src/linux-headers-*)
w=$base/$id

[[ ! -e $d ]] || { echo "Output already exists: $d" >&2; exit 2; }
[[ ! -e $w ]] || { echo "Workdir already exists: $w" >&2; exit 2; }
test -d "$h"
test -s "$k/guard-trial/boot.img"
cc_ver=$(aarch64-linux-gnu-gcc --version | sed -n '1p')
if ! grep -Fxq "CONFIG_CC_VERSION_TEXT=\"$cc_ver\"" "$k/guard-trial-kernel.config"; then
    # Accept Ubuntu security point-release of identical GCC 13.3.0 series when pinned .debs are not cached.
    [[ $cc_ver == "aarch64-linux-gnu-gcc (Ubuntu 13.3.0-"*") 13.3.0" ]] || {
        echo "Incompatible compiler: $cc_ver" >&2
        exit 2
    }
    echo "NOTE: using GCC 13.3.0 revision ($cc_ver) vs archived $(grep '^CONFIG_CC_VERSION_TEXT=' "$k/guard-trial-kernel.config")"
fi

mkdir -p "$d"
mkdir -m700 "$w"
cd "$w"

echo "=== [1/5] Linking control stage2 (unmodified unified-psi) ==="
cp -as "$v"/. ./
cp -asf "$obj"/. ./
link_kernel stage2

# Verify stage2 matches archived unified-psi Image except the 20-byte GNU build-id.
python3 - "$obj" "$k" "$w/stage2/Image" <<'PY'
from pathlib import Path
import sys
obj, k, stage2 = map(Path, sys.argv[1:])
old = (obj / "arch/arm64/boot/Image").read_bytes()
ctrl = stage2.read_bytes()
notes = (k / "kernel.notes").read_bytes()
i = old.index(notes) + 16
assert old[:i] == ctrl[:i] and old[i+20:] == ctrl[i+20:], "stage2 control Image differs outside build-id!"
assert old[i-16:i].endswith(b"GNU\0")
print("STAGE2_CONTROL_MATCH_OK")
PY

echo "=== [2/5] Compiling Android Binder IPC + BinderFS & updated kernel/configs.o ==="
mkdir -p "$w/binder-inc/generated" "$w/binder-config" "$w/drivers/android"
cat > "$w/binder-inc/generated/autoconf.h" <<'EOF'
#ifndef _SALAMI_BINDER_AUTOCONF_H
#define _SALAMI_BINDER_AUTOCONF_H
#include_next <generated/autoconf.h>
#define CONFIG_ANDROID_BINDER_IPC 1
#define CONFIG_ANDROID_BINDERFS 1
#define CONFIG_ANDROID_BINDER_DEVICES "binder,hwbinder,vndbinder"
#endif
EOF

python3 - "$k/guard-trial-kernel.config" "$w/binder-config/kernel.config" <<'PY'
from pathlib import Path
import sys
src, dst = map(Path, sys.argv[1:])
text = src.read_text()
old = "# CONFIG_ANDROID_BINDER_IPC is not set\n"
new = (
    "CONFIG_ANDROID_BINDER_IPC=y\n"
    "# CONFIG_ANDROID_BINDER_IPC_RUST is not set\n"
    "CONFIG_ANDROID_BINDERFS=y\n"
    'CONFIG_ANDROID_BINDER_DEVICES="binder,hwbinder,vndbinder"\n'
)
assert text.count(old) == 1, f"expected exactly one {old!r}"
dst.write_text(text.replace(old, new, 1))
PY

# Replace symlinked kernel/config_data.gz and kernel/configs.o with fresh local files (never mutate archives).
rm -f "$w/kernel/config_data.gz" "$w/kernel/configs.o"
gzip -n -f -9 -c "$w/binder-config/kernel.config" > "$w/kernel/config_data.gz"

python3 - "$w" "$h" <<'PY'
from pathlib import Path
import shlex
import subprocess
import sys

w = Path(sys.argv[1])
hdr = sys.argv[2]
old_prefix = "/opt/salami-build/phosh-hardened-mdss-icc-modclk-20261210/work/kernel"

def base_args(cmd_file: Path, dep_file: str):
    line = cmd_file.read_text().splitlines()[0]
    raw = line.split(" := ", 1)[1].replace(old_prefix, "/baseline")
    args = shlex.split(raw)
    assert args[0] == "aarch64-linux-gnu-gcc"
    # Replace -Wp,-MMD,... with a writable local dep file.
    args[1] = f"-Wp,-MMD,{dep_file}"
    # Insert generated header paths cleanly and place binder-inc BEFORE all generated/include dirs.
    inc_idx = args.index("-I/baseline/include")
    args.insert(inc_idx, f"-I{hdr}/arch/arm64/include/generated")
    uapi_idx = args.index("-I/baseline/include/uapi")
    args.insert(uapi_idx, f"-I{hdr}/arch/arm64/include/generated/uapi")
    args.insert(uapi_idx + 1, f"-I{hdr}/include/generated/uapi")
    args.insert(uapi_idx + 2, f"-I{hdr}/include")
    # Put binder-inc at the front of include search order (right after -nostdinc).
    nostd = args.index("-nostdinc")
    args.insert(nostd + 1, f"-I{w}/binder-inc")
    return args

# 1. Recompile kernel/configs.o with updated config_data.gz (and binder flags in config).
cfg_args = base_args(w / "kernel/.configs.o.cmd", str(w / "binder-config/configs.d"))
# Ensure output path is kernel/configs.o (already set in .configs.o.cmd).
subprocess.run(cfg_args, cwd=w, check=True)
print("COMPILED kernel/configs.o")

# 2. Compile the 4 Android Binder built-in objects using drivers/char/.mem.o.cmd as base.
drv_template = base_args(w / "drivers/char/.mem.o.cmd", str(w / "binder-config/binder.d"))
# Strip drivers/char specific -I and -DKBUILD_* and -o / source file args.
clean = []
skip_next = False
for tok in drv_template:
    if skip_next:
        skip_next = False
        continue
    if tok == "-o":
        skip_next = True
        continue
    if tok in ("-I/baseline/drivers/char", "-Idrivers/char", "-c", "/baseline/drivers/char/mem.c"):
        continue
    if tok.startswith(("-DKBUILD_MODFILE=", "-DKBUILD_BASENAME=", "-DKBUILD_MODNAME=", "-D__KBUILD_MODNAME=")):
        continue
    clean.append(tok)

for name in ("binder", "binder_alloc", "binder_netlink", "binderfs"):
    cmd = list(clean)
    cmd[1] = f"-Wp,-MMD,{w}/binder-config/{name}.d"
    cmd.extend([
        "-I/baseline/drivers/android",
        "-Idrivers/android",
        f'-DKBUILD_MODFILE="drivers/android/{name}"',
        f'-DKBUILD_BASENAME="{name}"',
        f'-DKBUILD_MODNAME="{name}"',
        f"-D__KBUILD_MODNAME={name}",
        "-c",
        "-o",
        f"drivers/android/{name}.o",
        f"/baseline/drivers/android/{name}.c",
    ])
    subprocess.run(cmd, cwd=w, check=True)
    print(f"COMPILED drivers/android/{name}.o")
PY

echo "=== [3/5] Rebuilding local thin archive vmlinux.a (relative paths) & linking stage3 ==="
# Never modify symlink target inside archived unified-psi tree!
# Extract the exact relative object list from the original thin archive (preserving order)
# and append the 4 drivers/android/*.o objects using Kbuild's cDPrST flags so:
# - kernel/configs.o resolves to our fresh local object (not unified-psi archive)
# - all paths remain relative and valid inside stage3/ via symlinks
test -L "$w/vmlinux.a"
python3 - "$w/vmlinux.a" "$w/binder-config/vmlinux-objs.txt" <<'PY'
from pathlib import Path
import re, sys
raw = Path(sys.argv[1]).read_bytes()
assert raw.startswith(b"!<thin>\n")
# Parse GNU extended filename table (// entry) and member headers cleanly.
# Every member path in Kbuild's thin archive ends with '/' inside the // table.
idx = raw.index(b"//")
hdr_size = int(raw[idx + 48:idx + 58].decode().strip())
table_start = idx + 60
table = raw[table_start:table_start + hdr_size].decode("ascii")
objs = [line[:-1] for line in table.splitlines() if line.endswith(".o/")]
assert len(objs) > 4000, f"unexpected member count: {len(objs)}"
assert "kernel/configs.o" in objs, "kernel/configs.o missing from thin archive"
assert not any(o.startswith("drivers/android/") for o in objs)
objs.extend([
    "drivers/android/binder.o",
    "drivers/android/binder_alloc.o",
    "drivers/android/binder_netlink.o",
    "drivers/android/binderfs.o",
])
Path(sys.argv[2]).write_text(" ".join(objs) + "\n")
print(f"VMLINUX_OBJS_COUNT={len(objs)}")
PY
rm -f "$w/vmlinux.a"
ln -sfn "$obj/vmlinux.a" "$w/vmlinux.a"
test ! -L "$w/kernel/configs.o"

link_kernel stage3 "$w/binder-config/vmlinux-objs.txt"

cd "$w/stage3"
vmlinux_syms=$(aarch64-linux-gnu-nm vmlinux)
grep -Eq ' binder_init$' <<< "$vmlinux_syms"
grep -Eq ' init_binderfs$' <<< "$vmlinux_syms"
aarch64-linux-gnu-objcopy --dump-section .notes=kernel.notes vmlinux notes-copy
sha256sum kernel.notes
gzip -dc "$obj/usr/initramfs_inc_data" | cmp - "$k/guard.cpio"
echo "STAGE3_BINDER_LINK_OK"

echo "=== [4/5] Recomputing runtime.sha256 & verifying self-check ==="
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

echo "=== [5/5] Repacking built-in/appended DTBs & AVB v4 boot.img ==="
python3 - "$repo" "$obj" "$d" "$w/new.runtime.sha256" "$w/binder-config/kernel.config" <<'PY'
from pathlib import Path as P
import hashlib
import runpy
import shutil
import struct
import sys

repo, obj, d, rt_path, cfg_path = map(P, sys.argv[1:])
pair_mod = runpy.run_path(str(repo / "scripts/peripherals/phb110-voice-pair.py"))
sha = lambda b: hashlib.sha256(b).hexdigest()

k = obj.parent
boot = (k / "guard-trial/boot.img").read_bytes()
assert sha(boot) == "e079aeade40a898312fea88c16f0093fb735c62ab7d19bfa77811247c3e5fab0"
old = (obj / "arch/arm64/boot/Image").read_bytes()
tree = (obj / "arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dtb").read_bytes()
runtime = rt_path.read_bytes()
new_notes = P("kernel.notes").read_bytes()

def bind(image, symbols, notes, rt):
    a, b = pair_mod["builtin"](image, symbols, tree)
    marker = pair_mod["RESERVED"].encode() + b"\0"
    assert tree.count(marker) == 1
    tag = (sha(notes) + " " + sha(rt)).encode() + b"\0"
    filled = tree.replace(marker, tag)
    raw = image[:a] + filled + image[b:]
    pair_mod["builtin"](raw, symbols, filled)
    assert notes in raw
    return raw + filled, filled, tag[:-1].decode()

orig, _, _ = bind(old, obj / "System.map", (k / "kernel.notes").read_bytes(), (k / "combined/runtime.sha256").read_bytes())
data, dt, new_pair = bind(P("Image").read_bytes(), P("System.map"), new_notes, runtime)
assert len(orig) < len(data) <= len(orig) + 4 * 1024 * 1024, f"unexpected Image size delta: {len(data) - len(orig)}"
assert struct.unpack_from("<I", boot, 8)[0] == len(orig)
assert boot[4096:4096 + len(orig)] == orig

offset = struct.unpack_from(">Q", boot, len(boot) - 44)[0]
assert offset == 94380032 and boot[offset:offset + 4] == b"AVB0" and not any(boot[offset + 28:offset + 32])
desc = offset + 256
assert boot[desc + 132:desc + 136] == b"boot"

def digest(buf, off, dsc):
    h = hashlib.sha256(buf[dsc + 136:dsc + 152])
    h.update(memoryview(buf)[:off])
    return h.digest()

assert digest(boot, offset, desc) == boot[desc + 152:desc + 184]
assert boot[:8] == b"ANDROID!" and struct.unpack_from("<I", boot, 12)[0] == 0
assert struct.unpack_from("<I", boot, 40)[0] == 4
footer = bytearray(boot[-64:])
assert footer[:4] == b"AVBf"
size = struct.unpack_from(">Q", footer, 28)[0]
meta = bytearray(boot[offset:offset + size])
assert struct.unpack_from(">Q", meta, 272)[0] == offset

out = bytearray(len(boot))
out[:4096] = boot[:4096]
struct.pack_into("<I", out, 8, len(data))
out[4096:4096 + len(data)] = data
offset = (4096 + len(data) + 4095) & ~4095
assert offset + size + 64 <= len(out)
struct.pack_into(">Q", meta, 272, offset)
struct.pack_into(">QQ", footer, 12, offset, offset)
out[offset:offset + size] = meta
out[-64:] = footer
desc = offset + 256
out[desc + 152:desc + 184] = digest(out, offset, desc)
assert out.count(dt) == 2 and digest(out, offset, desc) == out[desc + 152:desc + 184]
assert len(out) == 201326592

(d / "boot.img").write_bytes(out)
(d / "salami.dtb").write_bytes(dt)
(d / "kernel.notes").write_bytes(new_notes)
(d / "runtime.sha256").write_bytes(runtime)
(d / "pair").write_text(new_pair + "\n")
shutil.copyfile(cfg_path, d / "kernel.config")
shutil.copyfile(P("Image"), d / "Image")
shutil.copyfile(P("System.map"), d / "System.map")
PY

(
    cd "$d"
    sha256sum boot.img kernel.notes runtime.sha256 pair salami.dtb kernel.config > SHA256SUMS
    sha256sum --strict --quiet -c SHA256SUMS
    cat SHA256SUMS
    echo "PAIR: $(cat pair)"
)
echo "UNIFIED_BINDER_BUILD_DONE: $d"
