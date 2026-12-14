#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 4 ]]; then
    printf 'Usage: %s CANDIDATE_SOURCE STOCK_SOURCE ARM64_SYSROOT NEW_OUTPUT\n' "$0" >&2
    exit 2
fi

probes=$(cd -- "$(dirname -- "$0")" && pwd -P)
candidate=$(realpath -e -- "$1")
stock=$(realpath -e -- "$2")
sysroot=$(realpath -e -- "$3")
out=$(realpath -m -- "$4")
libdir=$sysroot/usr/lib/aarch64-linux-gnu
export PKG_CONFIG_SYSROOT_DIR="$sysroot"
export PKG_CONFIG_LIBDIR="$libdir/pkgconfig:$sysroot/usr/share/pkgconfig"
unset PKG_CONFIG_PATH
mkdir -- "$out"
ulimit -c 0
pkg-config --exact-version=1.38.0 qmi-glib
read -r -a qmi_cflags <<< "$(pkg-config --cflags qmi-glib)"
read -r -a qmi_libs <<< "$(pkg-config --libs qmi-glib)"

run_case() {
    local source=$1 mode=$2
    python3 - "$source/src/mm-broadband-modem-qmi.c" "$out/candidate-messaging-handler.c" <<'PY'
from pathlib import Path
import sys

source, result = map(Path, sys.argv[1:])
code = source.read_text()
start = code.index("static void\nmessaging_event_report_indication_cb (")
end = code.index("\nstatic gboolean\ncommon_setup_cleanup_messaging_unsolicited_events (", start)
result.write_text(code[start:end])
PY
    aarch64-linux-gnu-gcc --sysroot="$sysroot" -std=c11 -Wall -Wextra -Werror -O2 \
        "${qmi_cflags[@]}" -I"$out" "$probes/test-wms-ims-ack-wire.c" \
        -L"$libdir" -Wl,-rpath-link="$libdir" "${qmi_libs[@]}" -o "$out/$mode"
    python3 - "$sysroot" "$libdir" "$out/$mode" "$mode" <<'PY'
import os
import subprocess
import sys
import tty

sysroot, libdir, fixture, mode = sys.argv[1:]
master, slave = os.openpty()
try:
    tty.setraw(slave)
    subprocess.run([
        "qemu-aarch64-static", "-L", sysroot, "-E", f"LD_LIBRARY_PATH={libdir}",
        fixture, str(master), os.ttyname(slave), mode,
    ], pass_fds=(master,), timeout=15, check=True)
finally:
    os.close(slave)
    os.close(master)
PY
}

run_case "$stock" stock
run_case "$candidate" candidate
