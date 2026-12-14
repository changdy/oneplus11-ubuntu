"""Package the same UFS and RPMh kernel with the two verified modules in initramfs."""
import hashlib
import re
import sys
from pathlib import Path

here = Path(__file__).resolve().parent.parent / "regression-20261212"
pack = here.parent / "rpmh-boot-pack-20261212"
pair = here / "pair-mdss-1"
init = here / "module-handoff.sh"
names = ("msm.ko", "qcom-iris.ko")
expected = ("b884aed856e19f255cf84676617abeac930af405a46fbefabe538ec09e05b513",
            "1a3ad23d3f0d7970b74ac41515b7bc014b1dfa8614d7b407c6546a3b582fc7f9")


def sha(data):
    return hashlib.sha256(data).hexdigest()


def check(cond, why):
    if not cond:
        raise ValueError(why)


def pad(data, size=4):
    return data + b"\0" * (-len(data) % size)


def insert_modules(payload):
    check(sha(payload) == "e500d6b2177adeef601e4e53d24e8195cbc3cb652938a6712335627facd6bb57", "#4 expected")
    additions = b""
    for index, name in enumerate(names):
        path = ("etc/boot-" + name).encode() + b"\0"
        data = (pair / "candidate" / name).read_bytes()
        check(sha(data) == expected[index], "unexpected module " + name)
        fields = [0x76000 + index, 0o100400, 0, 0, 1, 0, len(data), 0, 0, 0, 0, len(path), 0]
        header = b"070701" + "".join("%08x" % val for val in fields).encode()
        additions += pad(header + path) + pad(data)
    root = (here.parents[1] / "scripts/initramfs/userdata-root.sh").read_bytes()
    tag = b"for m in dev proc sys run; do mount --move"
    check(root.count(tag) == 1, "unexpected switch_root code")
    new = Path(sys.argv[3]).read_bytes()
    off = 0
    for _ in range(128):
        header = payload[off:off+110]
        check(header.startswith(b"070701"), "invalid newc")
        size = int(header[54:62], 16)
        n = int(header[94:102], 16)
        start = (off + 110 + n + 3) & ~3
        end = (start + size + 3) & ~3
        if payload[off+110:off+109+n] == b"bin/userdata-root":
            check(payload[start:start+size] == root, "mismatched userdata script")
            record = header[:54] + ("%08x" % len(new)).encode() + payload[off+62:start]
            return pad(payload[:off] + additions + record + pad(new) + payload[end:], 512)
        off = end
    raise ValueError("no handoff script")


def recipe(name):
    check(re.fullmatch("mm-pair-[a-z0-9]+", name), "new name required")
    original = (pack / "guard-bcm-a.sh").read_bytes()
    check(sha(original) == "27868a2c42ade636d82e22d17992976e6f0cbd941ec6788dbfad302b4eb258b0", "new recipe")
    src = original.decode()
    anchor = 'build_image "$scratch/candidate" guard-bcm-a'
    check(src.count(anchor) == 1, "ambiguous build")
    edit = """\
extra="$repo/build/regression-20261212"
tool="$extra/module_pack.py"
(cd "$extra/pair-mdss-1"; sha256sum -c --strict SHA256SUMS)
sha256sum "$tool" "$extra/module-handoff.sh" "$extra/pair-mdss-1/SHA256SUMS" >> "$out/inputs.sha256"
mv "$scratch/userdata.cpio" "$scratch/stock.cpio"
python3 "$tool" "$scratch/stock.cpio" "$scratch/userdata.cpio"
cpio -it --quiet < "$scratch/userdata.cpio" > "$out/modules-initramfs-files.txt"
grep -vE '^etc/boot-(msm|qcom-iris)\\.ko$' "$out/modules-initramfs-files.txt" | cmp - "$out/initramfs-files.txt"
cpio -i --quiet --to-stdout bin/userdata-root < "$scratch/userdata.cpio" > "$out/userdata-root.sh"
sh -n "$out/userdata-root.sh"
cp "$extra/module-handoff.sh" "$out/"
cp "$extra/pair-mdss-1/SHA256SUMS" "$out/module-pair.sha256"
install -m 0400 "$scratch/userdata.cpio" "$cpio_source"
build_image "$scratch/candidate" """ + name
    with (pack / (name + ".sh")).open("x", newline="\n") as f:
        f.write(src.replace(anchor, edit))


if __name__ == "__main__":
    if len(sys.argv) == 2:
        recipe(sys.argv[1])
    else:
        with Path(sys.argv[2]).open("xb") as f:
            f.write(insert_modules(Path(sys.argv[1]).read_bytes()))
