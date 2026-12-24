#!/usr/bin/env bash
# Reproduce the host-side SoC check in a device-free ARM64 chroot.
# A changed result needs investigation, never count it as a hardware pass.
set -euo pipefail
umask 022
export LC_ALL=C
if (( EUID != 0 || $# < 4 )); then
    echo "Usage: sudo bash $0 NEW_OUTPUT LIBCDSPRPC.SO ARM64_DEP_DIR SDK_ROOT..." >&2
    exit 2
fi
out=$(realpath -m -- "$1")
rpc=$(realpath -e -- "$2")
deps=$(realpath -e -- "$3")
shift 3
src=$(realpath -e -- "$(dirname "$0")/../../probe-salami-htp.c")
mkdir -m 700 -- "$out"
g=$out/guest
mkdir -p "$g"/{lib,dev,sys/devices/soc0}
cp -L /usr/aarch64-linux-gnu/lib/{ld-linux-aarch64.so.1,libc.so.6,libm.so.6,libgcc_s.so.1,libdl.so.2,libstdc++.so.6,libpthread.so.0,librt.so.1} \
    "$deps"/{libyaml-0.so.2,libbsd.so.0,libmd.so.0} "$g/lib/"
install -m 644 "$rpc" "$g/lib/libcdsprpc.so.1"
ln -s libcdsprpc.so.1 "$g/lib/libcdsprpc.so"
install -m 755 "$(command -v qemu-aarch64-static)" "$g/qemu"
ulimit -c 0
{
    qemu-aarch64-static --version
    aarch64-linux-gnu-gcc --version
    sha256sum "$src" "$0" "$g"/lib/* "$g/qemu"
} >"$out/inputs.txt"

run() {
    local id=$1 log=$2 rc=0
    shift 2
    echo "$id" >"$g/sys/devices/soc0/soc_id"
    timeout -k 2 12 chroot --userspec=65534:65534 "$g" /qemu -E "LD_LIBRARY_PATH=$lib" \
        "/$version/probe" "$@" >"$log" 2>&1 || rc=$?
    printf 'exit=%d\n' "$rc" >>"$log"
    if (( rc > 1 )); then echo "Abnormal exit $rc in $log" >&2; exit 1; fi
}

printf 'SDK\ttarget\tstub73\t519_logCreate\t519_no_log_deviceCreate\t603_logCreate\n' >"$out/results.tsv"
for sdk in "$@"; do
    sdk=$(realpath -e -- "$sdk")
    version=${sdk##*/}
    [[ $version =~ ^[0-9]+(\.[0-9]+)+$ ]]
    mkdir "$g/$version"
    aarch64-linux-gnu-gcc -std=gnu11 -O2 -Wall -Wextra -Werror -I "$sdk/include/QNN" \
        "$src" -ldl -o "$g/$version/probe"
    sha256sum "$g/$version/probe" "$sdk/include/QNN/QnnSdkBuildId.h" >>"$out/inputs.txt"
    for target in aarch64-oe-linux-gcc11.2 aarch64-oe-linux-gcc9.3 aarch64-ubuntu-gcc9.4; do
        dir=$sdk/lib/$target
        lib=/$version/$target
        logs=$out/$version-$target
        mkdir "$g$lib" "$logs"
        install -m 644 "$dir/libQnnHtp.so" "$g$lib/"
        stub=no
        if [[ -f $dir/libQnnHtpV73Stub.so ]]; then
            install -m 644 "$dir/libQnnHtpV73Stub.so" "$g$lib/"
            stub=yes
        fi
        sha256sum "$g$lib"/* >>"$out/inputs.txt"
        run 519 "$logs/519.log" "$lib/libQnnHtp.so" htp --require-htp-time
        run 519 "$logs/519-explicit.log" "$lib/libQnnHtp.so" htp --no-log --require-htp-time
        # Only compare logCreate, which precedes the explicit SM8550 config.
        run 603 "$logs/603.log" "$lib/libQnnHtp.so" htp --require-htp-time
        for log in "$logs"/*.log; do
            grep -Eq '^QAIRT headers ([^,]+), backend \1 \(id 6\)$' "$log"
            grep -qx 'exit=1' "$log"
        done
        grep -q 'Detected Snapdragon SOC SM8550' "$logs/519.log"
        grep -Fq 'Unsupported SoC model (SnapdragonModel): 43' "$logs/519.log"
        grep -q '^logCreate: 4000 ' "$logs/519.log"
        code=$(awk '/^deviceCreate v73 unsigned PD:/ { print $5 }' "$logs/519-explicit.log")
        [[ $code == 14001 || $code == 14002 ]]
        grep -q 'Detected Snapdragon SOC QCS8550' "$logs/603.log"
        control=$(awk '/^logCreate:/ { print $2 }' "$logs/603.log")
        if [[ $target == aarch64-oe-linux-gcc11.2 ]]; then
            [[ $control == 0 && $stub == yes ]]
        else
            [[ $control == 4000 ]]
            grep -Fq 'Unsupported SoC model (SnapdragonModel): 66' "$logs/603.log"
        fi
        printf '%s\t%s\t%s\t4000\t%s\t%s\n' "$version" "$target" "$stub" "$code" "$control" >>"$out/results.tsv"
    done
done
cat "$out/results.tsv"
echo 'Reproduced Linux backend rejection. No DSP hardware in this test.'
