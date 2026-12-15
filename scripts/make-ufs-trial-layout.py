"""Describe two exact PHB110 GPT layouts for a read-only initramfs trial."""
import hashlib
from pathlib import Path
import re
import struct
import sys
import uuid
import zlib

SECTOR = 4096
ROOT_START = 107035392
ROOT_SECTORS = 64 * 1024**3 // SECTOR
ROOT_UUID = uuid.UUID("37027a3c-5209-47db-8ad5-000000000011")
LINUX_TYPE = uuid.UUID("0fc63daf-8483-4772-8e79-3d69d8477de4")


def require(value, message):
    if not value:
        raise ValueError(message)


def read_table(blob, base, header_lba, alternate):
    offset = (header_lba - base) * SECTOR
    h = bytearray(blob[offset:offset + SECTOR])
    size, crc = struct.unpack_from("<II", h, 12)
    require(h[:8] == b"EFI PART" and 92 <= size <= SECTOR, "GPT header")
    struct.pack_into("<I", h, 16, 0)
    require(zlib.crc32(h[:size]) == crc, "header CRC")
    require(struct.unpack_from("<QQ", h, 24) == (header_lba, alternate), "GPT location")
    entries_lba, count, stride, crc = struct.unpack_from("<QIII", h, 72)
    start = (entries_lba - base) * SECTOR
    require(stride == 128 and count > 0 and 0 <= start <= len(blob) - count * stride, "GPT entries")
    entries = blob[start:start + count * stride]
    require(zlib.crc32(entries) == crc, "entries CRC")
    return offset, start, h, entries


def trial_table(entries):
    table = bytearray(entries)
    i = 13 * 128
    name = table[i + 56:i + 128].decode("utf-16le").rstrip("\0")
    require(len(table) == 4096 and name == "userdata" and not any(table[i + 128:]), "stock entries")
    require(struct.unpack_from("<QQ", table, i + 32) == (4234843, 123812858), "stock userdata geometry")
    struct.pack_into("<Q", table, i + 40, ROOT_START - 1)
    j = i + 128
    table[j:j + 16] = LINUX_TYPE.bytes_le
    table[j + 16:j + 32] = ROOT_UUID.bytes_le
    struct.pack_into("<QQ", table, j + 32, ROOT_START, ROOT_START + ROOT_SECTORS - 1)
    label = "linux_root".encode("utf-16le")
    table[j + 56:j + 56 + len(label)] = label
    return table


def main(archive):
    sums = dict(row.split(None, 1)[::-1] for row in (archive / "SHA256SUMS").read_text().splitlines())
    rows = (archive / "gpt-layout.txt").read_text().splitlines()[1:]
    require(len(rows) == 6, "six LUNs required")
    for lun, row in enumerate(rows):
        disk, *values = row.split()
        length, sector, pbase, pcount, bbase, bcount = map(int, values)
        require(disk == "sd" + chr(ord("a") + lun) and sector == SECTOR and pbase == 0, "LUN geometry")
        last = length // sector - 1
        hashes, tables = [], []
        for side, base, count, loc, alt in (("primary", pbase, pcount, 1, last), ("backup", bbase, bcount, last, 1)):
            name = f"gpt/{disk}-gpt-{side}.bin"
            original = (archive / name).read_bytes()
            digest = hashlib.sha256(original).hexdigest()
            require(sums[name] == digest and len(original) == count * sector, name)
            off, start, header, table = read_table(original, base, loc, alt)
            tables.append((header[40:72], table))
            candidate = bytearray(original)
            if lun == 0:
                changed = trial_table(table)
                candidate[start:start + len(changed)] = changed
                struct.pack_into("<I", header, 88, zlib.crc32(changed))
                hsize = struct.unpack_from("<I", header, 12)[0]
                struct.pack_into("<I", header, 16, zlib.crc32(header[:hsize]))
                candidate[off:off + SECTOR] = header
                require(read_table(candidate, base, loc, alt)[3] == changed, "trial CRC")
            hashes.append((digest, hashlib.sha256(candidate).hexdigest()))
        require(tables[0] == tables[1], "stock GPT copies disagree")
        print(lun, length // 512, pcount, bbase, bcount, hashes[0][0], hashes[1][0], hashes[0][1], hashes[1][1])


def normalize(layout):
    """Validate a supplied layout and emit complete records for BusyBox read."""
    lines = layout.read_text(encoding="ascii").splitlines()
    require(len(lines) == 6, "expected six LUN records")
    output = []
    for lun, line in enumerate(lines):
        fields = line.split()
        require(len(fields) == 9 and fields[0] == str(lun), f"LUN {lun} order or fields")
        require(all(re.fullmatch(r"[1-9][0-9]*", n) for n in fields[1:5]), f"LUN {lun} geometry")
        sectors, primary, backup, count = map(int, fields[1:5])
        require(2 <= primary <= backup and (backup + count) * 8 == sectors, f"LUN {lun} bounds")
        require(all(re.fullmatch(r"[0-9a-f]{64}", h) for h in fields[5:]), f"LUN {lun} SHA-256")
        output.append(" ".join(fields))
    print("\n".join(output))


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "--normalize":
        normalize(Path(sys.argv[2]))
    elif len(sys.argv) == 2:
        main(Path(sys.argv[1]))
    else:
        sys.exit("Usage: make-ufs-trial-layout.py STOCK_DIRECTORY | --normalize LAYOUT")
