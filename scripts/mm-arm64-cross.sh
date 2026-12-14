#!/usr/bin/env bash
# Emit a Meson cross file for a prepared Ubuntu ARM64 development tree.
set -euo pipefail
[[ $# == 1 ]] || { echo "Usage: $0 ARM64_SYSROOT > arm64.ini" >&2; exit 2; }
sysroot=$(realpath -e -- "$1")
target_lib=$sysroot/usr/lib/aarch64-linux-gnu
[[ $sysroot =~ ^/[-a-zA-Z0-9_./+]+$ && -d $target_lib/pkgconfig && -d $sysroot/usr/share/pkgconfig ]]
cat <<EOF
[binaries]
c = ['aarch64-linux-gnu-gcc', '--sysroot=$sysroot']
ar = 'aarch64-linux-gnu-ar'
strip = 'aarch64-linux-gnu-strip'
pkg-config = 'pkg-config'
exe_wrapper = ['qemu-aarch64-static', '-L', '$sysroot']

[properties]
sys_root = '$sysroot'
pkg_config_libdir = ['$target_lib/pkgconfig', '$sysroot/usr/share/pkgconfig']
needs_exe_wrapper = true

[built-in options]
c_link_args = ['-L$target_lib', '-Wl,-rpath-link=$target_lib']

[host_machine]
system = 'linux'
cpu_family = 'aarch64'
cpu = 'aarch64'
endian = 'little'
EOF
