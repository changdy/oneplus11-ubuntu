#!/usr/bin/env bash
# No phone, passthrough or networking. Only a fresh virt machine per case.
set -euo pipefail
umask 077
export PYTHONDONTWRITEBYTECODE=1
[[ $# == 2 ]] || { echo 'Usage: run.sh CAMERA_BUILD NEW_OUTPUT' >&2; exit 2; }
cd "$(dirname "$0")/../../.."
build=$(realpath -e "$1")
out=$(realpath -m "$2")
lab=scripts/probes/imx890
mkdir "$out"
(cd "$build"; sha256sum -c --quiet --strict SHA256SUMS)
python3 "$lab/verify.py" "$build"
qemu=(qemu-system-aarch64 -nodefaults -cpu cortex-a72 -m 1024 -smp 2 -display none
      -serial stdio -monitor none -nic none -no-reboot)
"${qemu[@]}" -machine "virt,dumpdtb=$out/virt.dtb"
"$build/dtc" -q -I dtb -O dts -o "$out/virt.dts" "$out/virt.dtb"
cp -r "$build/modules" "$out/"
cp "$lab/guest.sh" "$out/"
aux=$(sed -n 's/^aux=//p' "$build/SOURCES.txt")
for scenario in no-vaf wrong-trios stream $aux; do
    echo "$scenario" > "$out/scenario"
    tar -C "$out" --format=ustar -cf "$out/$scenario.tar" guest.sh scenario modules
    python3 "$lab/virt.py" "$build" "$out/virt.dts" "$scenario" > "$out/$scenario.dts"
    "$build/dtc" -q -I dts -O dtb -o "$out/$scenario.dtb" "$out/$scenario.dts"
    log=$out/$scenario.log
    timeout -k 5 60 "${qemu[@]}" -machine virt -kernel "$build/Image" -dtb "$out/$scenario.dtb" \
        -drive "if=none,id=lab,file=$out/$scenario.tar,format=raw,readonly=on" \
        -device virtio-blk-device,drive=lab > "$log" 2>&1 || { tail -45 "$log"; exit 1; }
    grep -aFq "SALAMI_CAMERA_QEMU_PASS $scenario" "$log" && grep -aFq 'Power down' "$log" &&
        ! grep -aEq 'BUG:|WARNING:|Oops:|Kernel panic|SALAMI_CAMERA_QEMU_FAIL|imx890 .*dummy regulator' "$log" ||
        { tail -60 "$log"; exit 1; }
    grep -aE 'SALAMI_CAMERA_QEMU_PASS|PASS virtual|virtual IMX890 ID register|missing cam_vaf|Invalid number of trios' "$log"
done
python3 "$lab/trace.py" "$build" "$out/stream.log"
if [[ -f $build/ram/boot.img ]]; then
    log=$out/ram.log
    # Exercise the phone payload, including the full 180 s timer and restart2.
    timer=()
    if [[ ${VIRTUAL_TIMER:-0} == 1 ]]; then
        timer=(-accel tcg,thread=single -icount shift=1,align=off,sleep=off)
        echo "RAM reboot test uses QEMU virtual time"
    fi
    timeout -k 5 225 "${qemu[@]}" "${timer[@]}" -machine virt -kernel "$build/ram/Image" > "$log" 2>&1 ||
        { tail -45 "$log"; exit 1; }
    grep -aFq 'SALAMI_CAMERA_RAM_QEMU_PASS' "$log" &&
        grep -aFq 'SALAMI_CAMERA_RETURN_BOOTLOADER' "$log" &&
        grep -aFq "Restarting system with command 'bootloader'" "$log" &&
        ! grep -aEq 'BUG:|WARNING:|Oops:|Kernel panic' "$log" ||
        { tail -60 "$log"; exit 1; }
    if grep -q '^perf=' "$build/SOURCES.txt"; then
        test "$(grep -ac 'PASS virtual CAMSS VB2 SG/DC/SG' "$out/stream.log")" = 2
        grep -aFq 'PASS RAM allocator selection and capture variants' "$log"
        grep -aFq 'PASS sparse RAW10' "$log"
    fi
    if grep -q '^latency=' "$build/SOURCES.txt"; then
        grep -aFq 'PASS CPU0 latency request and restore on success and error' "$log"
    fi
    grep -aE 'PASS RAW10|PASS sparse RAW10|PASS CPU0 latency|PASS RAM allocator|PASS CCI policy|PASS RAM HTTP|SALAMI_CAMERA_|Restarting system' "$log"
fi
(cd "$out"; sha256sum *.log *.dtb *.tar > SHA256SUMS)
