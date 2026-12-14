#!/usr/bin/env bash
# Use the ARM64 objects from an existing Salami ModemManager build, without modifying it.
set -euo pipefail
if [[ $# != 3 ]]; then
    echo "Usage: $0 MM_OUTPUT ARM64_SYSROOT NEW_OUTPUT" >&2
    exit 2
fi
probes=$(cd -- "$(dirname -- "$0")" && pwd -P)
mm=$(realpath -e "$1")
sysroot=$(realpath -e "$2")
out=$(realpath -m "$3")
mkdir -- "$out"
ulimit -c 0
lib=$sysroot/usr/lib/aarch64-linux-gnu
export PKG_CONFIG_SYSROOT_DIR=$sysroot PKG_CONFIG_LIBDIR="$lib/pkgconfig:$sysroot/usr/share/pkgconfig"
unset PKG_CONFIG_PATH
pkg-config --exact-version=1.38.0 qmi-glib
read -ra flags <<< "$(pkg-config --cflags qmi-glib)"
read -ra libs <<< "$(pkg-config --libs qmi-glib)"
cd "$mm/build"
python3 - "$mm/source/src/mm-sms-qmi.c" "$out/submit-handler.c" <<'PY'
from pathlib import Path
import sys

src, out = map(Path, sys.argv[1:])
code = src.read_text()
ctx = code.index("typedef struct {", code.index("/* Send the SMS */"))
stop = code.index("} SmsSendContext;", ctx) + len("} SmsSendContext;")
start = code.index("static void sms_send_next_part (GTask *task);", stop)
end = code.index("static void\nsend_from_storage_ready (", start)
out.write_text(code[ctx:stop] + "\n" + code[start:end])
PY
aarch64-linux-gnu-gcc --sysroot="$sysroot" -std=gnu11 -O2 -DHAVE_CONFIG_H \
    -Wall -Wextra -Werror -Wno-unused-parameter -I"$out" -I. -Isrc -I../source/src \
    -Iinclude -I../source/include -Ilibmm-glib -Ilibmm-glib/generated -I../source/libmm-glib \
    "${flags[@]}" "$probes/test-wms-submit-wire.c" src/libhelpers.a \
    -Llibmm-glib -lmm-glib -L"$lib" -Wl,-rpath-link="$lib" "${libs[@]}" -lsystemd -o "$out/test"
python3 -I - "$sysroot" "$lib" "$out/test" <<'PY'
import os
from pathlib import Path
import select
import struct
import subprocess
import sys
import tty

root, lib, program = sys.argv[1:]
master, slave = os.openpty()
tty.setraw(slave)
# Raw message TLV from the 2026-12-11 explicit IMS test, excluding its separate IMS TLV.
expected = bytes.fromhex("011100060e0000010005810100f100000331580c")
cmd = ["qemu-aarch64-static", "-L", root, "-E",
       f"LD_LIBRARY_PATH={Path.cwd()}/libmm-glib:{lib}", program, os.ttyname(slave)]
with subprocess.Popen(cmd) as proc:
    try:
        for error in (54, 56, 0):
            frame = b""
            while len(frame) < 3 or len(frame) < 1 + int.from_bytes(frame[1:3], "little"):
                if not select.select([master], [], [], 5)[0]:
                    raise TimeoutError("no complete WMS request on the pseudo-terminal")
                frame += os.read(master, 4096)
            header = struct.unpack_from("<BHBBBBHHH", frame)
            txn = header[6]
            assert header == (1, len(frame)-1, 0, 5, 7, 0, txn, 0x20, len(expected)), header
            assert frame[13:] == expected, frame[13:].hex()
            print("Raw Send 0x0020; 3GPP PDU equal to prior no-VP case; IMS TLV absent", flush=True)
            fields = struct.pack("<BHHH", 2, 4, bool(error), error)
            if error == 54:
                fields += bytes.fromhex("12 0300 7f00 00")
            elif not error:
                fields += bytes.fromhex("01 0200 4300")
            response = struct.pack("<BHBBBBHHH", 1, 12 + len(fields), 128, 5, 7, 2,
                                   txn, 0x20, len(fields)) + fields
            if os.write(master, response) != len(response):
                raise OSError('short write')
        if proc.wait(timeout=5):
            raise RuntimeError("ModemManager callback regression failed")
        assert not select.select([master], [], [], 0.1)[0], "unexpected extra WMS request"
    finally:
        if proc.poll() is None:
            proc.kill()
        os.close(master)
        os.close(slave)
print("PASS: private pseudo-terminal only, no physical modem")
PY
