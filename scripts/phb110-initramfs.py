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


def compose(archive, modules, handoff, *, gadget=None):
    checked(archive, BASE)
    additions = b""
    for index, name in enumerate(("msm.ko", "qcom-iris.ko")):
        path = ("etc/boot-" + name).encode() + b"\0"
        data = (modules / name).read_bytes()
        fields = [0x76000 + index, 0o100400, 0, 0, 1, 0, len(data), 0, 0, 0, 0, len(path), 0]
        header = b"070701" + "".join("%08x" % val for val in fields).encode()
        additions += pad(header + path) + pad(data)
    # Keep all historical, digest-pinned reconstructions byte-for-byte.
    # Only an explicit guard trial replaces /init and the diagnostic helper.
    original = {
        b"init": "9768eaa1c4054f024a0af283487541abf21683de99911b2ec0dee3f6fe2005b0",
        b"bin/userdata-root": "4bc4ffcfc6d9abd3b9055b106fcd9765344a96fc386882a39767a84476794b60",
        b"bin/salami-usb-gadget": "cff655e56225413d670aa95af1d0a3ab7648d31f27d68bb8b828c856c2d624e7",
    }
    replacements = {b"bin/userdata-root": handoff}
    if gadget is not None:
        replacements[b"init"] = (Path(__file__).parent / "initramfs/ufs-trial-init.sh").read_bytes()
        replacements[b"bin/salami-usb-gadget"] = gadget
    result = bytearray()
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
        if name in original:
            checked(archive[start:start+size], original.pop(name))
        if name == b"bin/userdata-root":
            result.extend(additions)
        if name in replacements:
            data = replacements.pop(name)
            result.extend(header[:54] + ("%08x" % len(data)).encode() + archive[offset+62:start])
            result.extend(pad(data))
        else:
            result.extend(archive[offset:end])
        if not original and not replacements:
            result.extend(archive[end:])
            return pad(bytes(result), 512)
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
    elif action == "guard-trial":
        cpio, drivers, script, gadget, dest = map(Path, args)
        result = compose(cpio.read_bytes(), drivers, script.read_bytes(), gadget=gadget.read_bytes())
    else:
        raise SystemExit("choose extract, assemble or guard-trial")
    with dest.open("xb") as output:
        output.write(result)
