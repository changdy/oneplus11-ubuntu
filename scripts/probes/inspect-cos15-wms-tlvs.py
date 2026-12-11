"""Verify the IMS send and ACK field layout in the signed COS15 831 vendor image."""

from hashlib import sha256
from pathlib import Path
from struct import unpack_from
from subprocess import check_output
import sys


library = Path(sys.argv[1])
elf = library.read_bytes()
digest = sha256(elf).hexdigest()
if digest != "ee0caa2c360d74249ea0703093ac2f13eb8b5051b9e6a5c4ab849dc895dba3f0":
    raise SystemExit("The Qualcomm library differs from the verified COS15 831 vendor image.")
print(f"libqmiservices.so SHA-256 {digest}")


def fields(fmt, offset):
    return unpack_from("<" + fmt, elf, offset)


phoff, = fields("Q", 32)
entry_size, entry_count = fields("HH", 54)
segments = []
for index in range(entry_count):
    kind, _, offset, address, _, size = fields("IIQQQQ", phoff + index * entry_size)
    if kind == 1:
        segments.append((address, address + size, offset))


def offset_of(address):
    for start, end, offset in segments:
        if start <= address < end:
            return offset + address - start
    raise ValueError(f"Address {address:#x} is outside file-backed segments.")


def virtual(fmt, address):
    return fields(fmt, offset_of(address))


symbol = [line.split()[0] for line in check_output(["nm", "-D", str(library)], text=True).splitlines()
          if line.endswith(" D wms_qmi_idl_service_object_v01")]
service, = map(lambda address: int(address, 16), symbol)
assert virtual("III", service) == (6, 1, 5)
request_count, = virtual("H", service + 16)
requests, = virtual("Q", service + 24)
type_table, = virtual("Q", service + 48)
message_table, = virtual("Q", type_table + 16)


def optional_fields(message_id):
    for index in range(request_count):
        request_id, message_index, _ = virtual("HHH", requests + index * 6)
        if request_id == message_id:
            break
    else:
        raise ValueError(f"WMS message {message_id:#x} is absent.")
    assert message_index < 4096
    size, _, descriptor = virtual("IIQ", message_table + message_index * 16)
    cursor = offset_of(descriptor)
    result = {}
    while True:
        flags = elf[cursor]
        cursor += 1
        if flags & 0x40:
            tag = elf[cursor]
            cursor += 1
        kind = elf[cursor]
        cursor += 1
        assert not (kind & 0x78)
        width = 2 if kind & 0x80 else 1
        value = int.from_bytes(elf[cursor:cursor + width], "little")
        cursor += width
        if (kind & 7) == 7:
            cursor += 2
        if flags & 0x40:
            validity = value - (flags & 0x0f)
            result[tag] = (validity, value)
        if flags & 0x80:
            return size, result


for message, tag, expected_size, expected in (
    (0x20, 0x13, 316, (286, 287)),
    (0x37, 0x12, 40, (36, 37)),
):
    size, options = optional_fields(message)
    assert size == expected_size and options[tag] == expected
    print(f"WMS {message:#06x}, IMS TLV {tag:#04x}, struct size {size}, valid/value offsets {expected}")
