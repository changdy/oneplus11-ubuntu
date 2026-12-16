#!/usr/bin/env python3
"""Pair the three PHB110 voice packages to one USB kernel, including its temporary RAM view."""
import hashlib
import io
import os
from pathlib import Path
import re
import runpy
import shutil
import subprocess
import sys
import tarfile

ROOT = Path(__file__).resolve().parents[2]
OLD_NOTES = "27ffc4426d6d835b1b5eefed88942f827b15e3239f1eb6652fc42dd916d14395"
USB_NOTES = "f1454aba7a9a308979595a9c4ad8745e8804f95938f28a38e7e5d6ce06fea3c4"
LIB = Path("usr/lib/salami")
VOICE = LIB / "voice"
UPLINK = LIB / "voice-uplink"
PACKAGES = {
    "base": ("salami-voice", "1.0+phb110.20261214+recovery1"),
    "handoff": ("salami-voice-handoff", "1.0+phb110.20261214"),
    "uplink": ("salami-voice-uplink", "1.0+phb110.20261215+retry1"),
}
# Installed files come from local, unmodified copies of the three device packages.
INSTALLED = {
    "salami-voice_arm64.deb": "4e96588a1f9601895fc7d3da08f101d65e26ccaefe3d1d43668151aca2ab0007",
    "salami-voice-handoff_arm64.deb": "80c4e2f217830631bd0df2b7200486afa0194c8b03acf4370a42a682bb93196a",
    "v1/salami-voice-uplink_arm64.deb": "21b0a3d2f5b288c7fd1b535a99666fd70351910c3c1ed1793685424644fd36b5",
}
HOOK = b"""if /bin/sh /bin/usb-voice-stage; then
    report "USB voice pair active, temporary read-only views"
else
    if [ "$?" = 42 ]; then
        # An incomplete rollback must never start a partially paired service.
        mkdir -p /run/systemd/system
        for unit in salami-voice-prepare salami-voice-router; do
            ln -s /dev/null "/run/systemd/system/$unit.service" || diagnostics "REJECT incomplete voice view"
        done
        report "USB voice rollback incomplete, services masked for this boot"
    else
        report "USB voice skipped, original package views retained"
    fi
fi
"""


def need(ok, what):
    if not ok:
        raise ValueError(what)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def check(path, expected):
    need(sha(path.read_bytes()) == expected, f"unexpected input {path.name}")


def change(path, old, new, count=1):
    data = path.read_text()
    need(data.count(old) == count, f"unexpected template in {path.name}")
    path.write_text(data.replace(old, new))


def files(base):
    result = {}
    for f in sorted(base.rglob("*")):
        need(not f.is_symlink(), f"unexpected symlink {f.name}")
        if not f.is_dir():
            name = str(f.relative_to(base))
            need(f.is_file() and re.fullmatch(r"[a-zA-Z0-9./_-]+", name), "unexpected package path")
            result[name] = f.read_bytes()
    return result


def manifest(data):
    return "".join(f"{sha(data[path])}  {path}\n" for path in sorted(data)).encode()


def run(*args, **kw):
    return subprocess.run(args, check=True, **kw)


def install_inputs(inputs, archived, dest):
    installed = dest / "installed"
    for path, expected in INSTALLED.items():
        check(archived / path, expected)
        run("dpkg-deb", "-x", archived / path, installed)
    old = files(installed)
    (dest / "installed.sha256").write_bytes(manifest(old))
    check(inputs / "modules/SHA256SUMS", "652293923acb5711ac4f7d7b093ea01e4cda68b0ef8b72f5efbf8bd1194c1e59")
    for part in ("modules", "format", *PACKAGES):
        run("sha256sum", "--strict", "--quiet", "-c", "SHA256SUMS", cwd=inputs / part)
        if part != "base" and part != "handoff":
            run("sha256sum", "--strict", "--quiet", "-c", inputs / part / "inputs.sha256", cwd=ROOT)
    (dest / "templates").mkdir()
    for part, (pkg, version) in PACKAGES.items():
        deb = inputs / part / f"{pkg}_arm64.deb"
        directory = dest / "templates" / part
        run("dpkg-deb", "-R", deb, directory)
        control = (directory / "DEBIAN/control").read_text().splitlines()
        need({f"Package: {pkg}", f"Version: {version}", "Architecture: arm64"}.issubset(control), "package mismatch")
    base = dest / "templates/base"
    view = base / VOICE
    run("sha256sum", "--strict", "--quiet", "-c", VOICE / "files.sha256", cwd=base)
    for module in ("snd-q6apm", "q6apm-dai", "q6apm-lpass-dais", "q6prm"):
        check(view / f"{module}.ko", sha((inputs / "modules/voice" / f"{module}.ko").read_bytes()))
    check(view / "salamisnd-tplg.bin", "d102f7ab7601559a6a0adaa851481e3d12977d1d55b8f39a1629f070814ffad9")
    for path in ("voice-audio", "voice-monitor"):
        source = "salami-voice-audio.py" if path == "voice-audio" else "observe-salami-outgoing-call.py"
        check(base / LIB / path, sha((ROOT / "scripts" / source).read_bytes()))
    handoff = dest / "templates/handoff" / LIB / "voice-handoff/voice-audio"
    route = dest / "templates/uplink" / UPLINK
    check(handoff, sha((base / LIB / "voice-audio").read_bytes()))
    for name in ("monitor", "audio"):
        check(route / (name + ".py"), sha((base / LIB / ("voice-" + name)).read_bytes()))
    check(route / "format.ko", sha((inputs / "format/salami-voice-format.ko").read_bytes()))
    # Keep both notes checks mandatory. Only the two unlinked templates have placeholders.
    stock = view / "stock.sha256"
    before = sha(stock.read_bytes())
    change(stock, OLD_NOTES + "  sys/kernel/notes", "@KERNEL@  sys/kernel/notes")
    change(route / "uplink.py", OLD_NOTES, "@KERNEL@")
    change(view / "files.sha256", before + "  usr/lib/salami/voice/stock.sha256",
           "@STOCK@  usr/lib/salami/voice/stock.sha256")
    # On a temporary boot the pending marker lives in tmpfs. Never hide a
    # pre-existing failure from the installed voice service.
    prepare = view / "prepare"
    before = sha(prepare.read_bytes())
    pending = "pending=/var/lib/salami-voice/pending"
    change(prepare, pending, pending + """
if [ -f /run/salami-usb-voice/active ]; then
    test ! -e "$pending"
    pending=/run/salami-usb-voice/pending
fi""")
    change(view / "files.sha256", before, sha(prepare.read_bytes()))
    run("sh", "-n", prepare)
    for part in PACKAGES:
        for name, data in files(dest / "templates" / part / "usr").items():
            if not name.startswith("lib/salami/"):
                need(old.get("usr/" + name) == data, "unexpected change to installed units or firmware")


def runtime(directory):
    items = {}
    for part in PACKAGES:
        group = files(directory / part / LIB)
        need(not items.keys() & group.keys(), "file owned by two packages")
        items.update(group)
    return items


def archive(dest):
    tree = runtime(dest / "templates")
    tree["paths"] = "".join(f"{p}\n" for p in sorted(tree)).encode()
    tree["installed.sha256"] = (dest / "installed.sha256").read_bytes()
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w", format=tarfile.USTAR_FORMAT) as stream:
        for name, data in sorted(tree.items()):
            info = tarfile.TarInfo(name)
            info.size = len(data)
            info.mode = 0o755 if data.startswith((b"#!", b"\x7fELF")) and not name.endswith(".ko") else 0o644
            stream.addfile(info, io.BytesIO(data))
    return buf.getvalue()


def stage(usb, inputs, archived, dest, *, extra_files=(), require_voice=False):
    install_inputs(inputs, archived, dest)
    current = runpy.run_path(str(ROOT / "scripts/phb110-initramfs.py"))
    pad = current["pad"]
    data = (usb / "guard.cpio").read_bytes()
    handoff = (usb / "guard-handoff").read_bytes()
    tail = b"for m in dev proc sys run; do"
    need(handoff.count(tail) == 1, "unexpected guard handoff")
    hook = HOOK
    if require_voice:
        hook += b'[ -s /run/salami-usb-voice/active ] || diagnostics "REJECT server voice pair"\n'
    updated = handoff.replace(tail, hook + tail)
    (dest / "guard-handoff").write_bytes(updated)
    run("sh", "-n", dest / "guard-handoff")
    helper = ROOT / "scripts/initramfs/usb-voice-stage.sh"
    run("sh", "-n", helper)
    extra = [(b"etc/usb-voice.tar", archive(dest)), (b"bin/usb-voice-stage", helper.read_bytes())]
    extra.extend(extra_files)
    off = 0
    while off < len(data):
        hdr = data[off:off+110]
        need(hdr.startswith(b"070701"), "invalid cpio")
        count, size = int(hdr[94:102], 16), int(hdr[54:62], 16)
        start = (off + 110 + count + 3) & ~3
        end = (start + size + 3) & ~3
        name = data[off+110:off+109+count]
        if name == b"bin/userdata-root":
            need(data[start:start+size] == handoff, "wrong embedded guard script")
            result = bytearray(data[:off])
            for index, (path, body) in enumerate(extra):
                fields = (0x77000 + index, 0o100400, 0, 0, 1, 0, len(body), 0, 0, 0, 0, len(path)+1, 0)
                result += pad(b"070701" + b"".join(b"%08x" % i for i in fields) + path + b"\0") + pad(body)
            result += hdr[:54] + b"%08x" % len(updated) + data[off+62:start] + pad(updated) + data[end:]
            (dest / "guard.cpio").write_bytes(pad(bytes(result), 512))
            return
        off = end
    raise ValueError("missing guard handoff")


def pair(dest, target, notes):
    digest = sha(notes.read_bytes())
    if target == "usb":
        need(digest == USB_NOTES, "wrong USB kernel")
    else:
        need(target == "combined" and digest not in (OLD_NOTES, USB_NOTES), "unexpected combined kernel")
    folder = dest / target
    shutil.copytree(dest / "templates", folder)
    view = folder / "base" / VOICE
    change(view / "stock.sha256", "@KERNEL@", digest)
    change(view / "files.sha256", "@STOCK@", sha((view / "stock.sha256").read_bytes()))
    change(folder / "uplink" / UPLINK / "uplink.py", "@KERNEL@", digest)
    run("sha256sum", "--strict", "--quiet", "-c", VOICE / "files.sha256", cwd=folder / "base")
    wanted = manifest(runtime(folder))
    (folder / "runtime.sha256").write_bytes(wanted)
    (folder / "pair").write_text(f"{digest} {sha(wanted)}\n")
    version = "1.0+phb110.20261215+pair1." + digest[:12]
    for part, (pkg, old) in PACKAGES.items():
        control = folder / part / "DEBIAN/control"
        change(control, "Version: " + old + "\n", "Version: " + version + "\n")
        if part != "base":
            change(control, "(= 1.0+phb110.20261214)", f"(= {version})", 1 if part == "handoff" else 2)
        else:
            change(control, "For the installed 7.3.5 Salami kernel with the 2026-12-13 boot repair.",
                   "Paired with one PHB110 USB recovery kernel. Retain the installed fallback.")
        run("dpkg-deb", "--root-owner-group", "--build", folder / part, folder / f"{pkg}_arm64.deb")
    (folder / "SHA256SUMS").write_bytes(manifest({p.name: p.read_bytes() for p in folder.iterdir() if p.is_file()}))


PROP = "oneplus,salami-voice-pair"
RESERVED = "0" * 64 + " " + "0" * 64


def reserve(source):
    # FDT_HANDOFF selects the built-in Salami tree on the real phone. Create
    # the property before Kbuild, including its full final allocation.
    need(PROP not in source.read_text(), "pair already present")
    with source.open("a") as f:
        f.write('\n/ { ' + PROP + ' = "' + RESERVED + '"; };\n')


def verify_tree(tools, source, target, pair):
    def dts(path):
        return subprocess.check_output([tools / "dtc", "-q", "-s", "-I", "dtb", "-O", "dts", path])

    old, new = dts(source), dts(target)
    line = f'\t{PROP} = "{pair}";\n'.encode()
    need(PROP.encode() not in old and new.count(line) == 1 and new.replace(line, b"") == old,
         "unexpected DTB change")


def builtin(image, symbols, expected):
    addresses = {}
    for line in symbols.read_text().splitlines():
        pieces = line.split()
        if len(pieces) == 3 and pieces[2] in ("_text", "__dtb_start", "__dtb_end"):
            need(pieces[2] not in addresses, "duplicate image symbol")
            addresses[pieces[2]] = int(pieces[0], 16)
    start = addresses["__dtb_start"] - addresses["_text"]
    end = addresses["__dtb_end"] - addresses["_text"]
    need(0 < start < end <= len(image) and image[start:end] == expected and image.count(expected) == 1,
         "unexpected built-in Salami tree")
    return start, end


def finish(tools, source, obj, dest):
    # Like the appended DTB, this fixed-width field is package metadata.
    # The ELF and kernel notes identify the link with an empty field. Only
    # fill these 129 bytes in the flat boot payload, before the AVB hash.
    pair = (dest / "combined/pair").read_text().strip()
    need(pair == sha((dest / "kernel.notes").read_bytes()) + " " +
         sha((dest / "combined/runtime.sha256").read_bytes()), "wrong final pair")
    arm = obj / "arch/arm64/boot"
    template = arm / "dts/qcom/sm8550-oneplus-salami.dtb"
    verify_tree(tools, source, template, RESERVED)
    tree = template.read_bytes()
    marker = RESERVED.encode() + b"\0"
    need(tree.count(marker) == 1, "wrong property placeholder")
    image = (arm / "Image").read_bytes()
    symbols = obj / "System.map"
    start, end = builtin(image, symbols, tree)
    filled = tree.replace(marker, pair.encode() + b"\0")
    need(len(tree) == len(filled), "DTB size changed")
    final = dest / "salami.dtb"
    final.write_bytes(filled)
    verify_tree(tools, source, final, pair)
    packed = image[:start] + filled + image[end:]
    builtin(packed, symbols, filled)
    (obj / "Image-dtb").write_bytes(packed + filled)
    print("Verified linked built-in and appended Salami DTBs", start, end)


def attach(tools, source, target, pair):
    # QEMU virt has its own hardware and does not select the Salami tree.
    need(re.fullmatch(r"[0-9a-f]{64} [0-9a-f]{64}", pair), "invalid voice binding")
    prop = PROP
    overlay = target.with_suffix(".dtbo")
    src = '/dts-v1/; /plugin/; &{/} { ' + prop + ' = "' + pair + '"; };\n'
    run(tools / "dtc", "-I", "dts", "-O", "dtb", "-o", overlay, input=src.encode())
    run(tools / "fdtoverlay", "-i", source, "-o", target, overlay)

    verify_tree(tools, source, target, pair)


if __name__ == "__main__":
    os.umask(0o077)
    action, *args = sys.argv[1:]
    if action == "stage":
        stage(*map(Path, args))
    elif action == "pair":
        directory, kind, notes_path = args
        pair(Path(directory), kind, Path(notes_path))
    elif action == "attach":
        directory, original, new, tag = map(Path, args)
        attach(directory, original, new, tag.read_text().strip())
    elif action == "reserve":
        reserve(*map(Path, args))
    elif action == "finish":
        finish(*map(Path, args))
    else:
        sys.exit("expected stage, pair or attach")
