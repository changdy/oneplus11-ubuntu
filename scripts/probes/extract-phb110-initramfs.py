#!/usr/bin/env python3
from pathlib import Path
import sys
import zlib

image_path, archive_path = (Path(arg) for arg in sys.argv[1:])
image = image_path.read_bytes()
view = memoryview(image)
archives = []
offset = -1
while (offset := image.find(b"\x1f\x8b\x08", offset + 1)) >= 0:
    try:
        probe = zlib.decompressobj(31).decompress(view[offset:], 6)
    except zlib.error:
        continue
    if probe == b"070701":
        archives.append(offset)
if len(archives) != 1:
    raise SystemExit(f"{image_path}: expected one embedded newc archive, found {archives}")
stream = zlib.decompressobj(31)
cpio = stream.decompress(view[archives[0]:])
if not stream.eof or b"TRAILER!!!\x00" not in cpio:
    raise SystemExit(f"{image_path}: incomplete embedded initramfs")
archive_path.write_bytes(cpio)
