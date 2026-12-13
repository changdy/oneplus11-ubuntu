#!/usr/bin/env python3
"""Preserve the PHB110 firmware, file order, metadata and alignment of the installed #4 archive."""
import hashlib
import re
import sys
import zlib
from pathlib import Path

BASE = "e500d6b2177adeef601e4e53d24e8195cbc3cb652938a6712335627facd6bb57"
FIXED = "b8a10cc21830bf5674f8a650a6e151b1bf09da1849cf0c8d512700f5af374215"


def checked(data, expected):
    if hashlib.sha256(data).hexdigest() != expected:
        raise ValueError("unexpected SHA-256, wanted " + expected)
    return data


def extract(image):
    offset = -1
    while (offset := image.find(b"\x1f\x8b\x08", offset + 1)) >= 0:
        stream = zlib.decompressobj(31)
        try:
            data = stream.decompress(memoryview(image)[offset:], 6)
        except zlib.error:
            continue
        if data == b"070701":
            data += stream.decompress(stream.unconsumed_tail)
            if stream.eof:
                return checked(data, BASE)
    raise ValueError("installed #4 initramfs not found")


def pad(data, size=4):
    return data + b"\0" * (-len(data) % size)


def assemble(archive, modules, handoff):
    return checked(compose(archive, modules, handoff), FIXED)


def compose(archive, modules, handoff):
    checked(archive, BASE)
    additions = b""
    for index, name in enumerate(("msm.ko", "qcom-iris.ko")):
        path = ("etc/boot-" + name).encode() + b"\0"
        data = (modules / name).read_bytes()
        fields = [0x76000 + index, 0o100400, 0, 0, 1, 0, len(data), 0, 0, 0, 0, len(path), 0]
        header = b"070701" + "".join("%08x" % val for val in fields).encode()
        additions += pad(header + path) + pad(data)
    scripts = Path(__file__).resolve().parent / "initramfs"
    offset = 0
    for _ in range(128):
        header = archive[offset:offset+110]
        if not header.startswith(b"070701"):
            raise ValueError("invalid newc")
        size = int(header[54:62], 16)
        n = int(header[94:102], 16)
        start = (offset + 110 + n + 3) & ~3
        end = (start + size + 3) & ~3
        name = archive[offset+110:offset+109+n]
        if name in (b"init", b"bin/userdata-root"):
            source = "ufs-trial-init.sh" if name == b"init" else "userdata-root.sh"
            if archive[start:start+size] != (scripts / source).read_bytes():
                raise ValueError("wrong " + source)
        if name == b"bin/userdata-root":
            record = header[:54] + ("%08x" % len(handoff)).encode() + archive[offset+62:start]
            return pad(archive[:offset] + additions + record + pad(handoff) + archive[end:], 512)
        offset = end
    raise ValueError("no userdata handoff")


if __name__ == "__main__":
    action, *args = sys.argv[1:]
    if action == "extract":
        boot, dest = map(Path, args)
        image = checked(boot.read_bytes(), "258aa4ad2c94a1ada036c9422b91acc6243639c0ccc3e90c02246b15ef62a18b")
        host, = set(re.findall(rb"Linux version 7\.3\.5-salami-phosh-adsp-rpmh-trial \(root@([\w.-]+)\)", image))
        print(host.decode("ascii"))
        result = extract(image)
    elif action == "assemble":
        cpio, drivers, script, dest = map(Path, args)
        result = assemble(cpio.read_bytes(), drivers, script.read_bytes())
    else:
        raise SystemExit("choose extract or assemble")
    with dest.open("xb") as output:
        output.write(result)
