#!/usr/bin/env bash
# Exercise the exact offline SSC Image with dummy devices only. No phone access.
set -euo pipefail
if [[ $# != 1 ]]; then
    echo "Usage: $0 SSC_TRIAL_OUTPUT" >&2
    exit 2
fi
probe=$(cd "$(dirname "$0")" && pwd)
cd "$1"
sha256sum --strict --quiet -c SHA256SUMS
for file in kernel.notes salami.dtb ssc-trial/{Image,boot.img}; do
    grep -Fqx "$(sha256sum "$file")" SHA256SUMS
done
cmp repaired/kernel.config ssc-trial/kernel.config
scratch=$(mktemp -d)
trap 'rm -f "$scratch"/{qemu.log,ssc-helpers.inc,test-early}; rmdir "$scratch"' EXIT
log=$scratch/qemu.log
# Extract the helper bodies from this build's private kernel overlay.
drivers=image-kernel-upper/drivers
{
    sed -n '/^static int smp2p_update_bits(/,/^}/p
        /^#define SALAMI_SEE_AWAKE/,/^static DEFINE_SIMPLE_DEV_PM_OPS/{ /^static DEFINE_SIMPLE_DEV_PM_OPS/!p; }' \
        "$drivers/soc/qcom/smp2p.c"
    sed -n '/^static void qcom_pas_salami_sensor_smem(/,/^}/p' "$drivers/remoteproc/qcom_q6v5_pas.c"
} > "$scratch/ssc-helpers.inc"
aarch64-linux-gnu-gcc -static -O2 -Wall -Werror -I"$scratch" \
    "$probe/test-salami-ssc-early.c" -o "$scratch/test-early"
qemu-aarch64-static "$scratch/test-early"
# Empty virtual drives. The real Salami init must reject their geometry.
drives=()
for i in {0..5}; do
    drives+=(-blockdev "driver=null-co,node-name=lun$i,size=8388608,read-zeroes=on"
             -device "virtio-blk-device,drive=lun$i,serial=salami-qemu-lun$i")
done
timeout 75 qemu-system-aarch64 -M virt -cpu cortex-a72 -m 1024 -smp 2 \
    -nodefaults -display none -serial stdio -monitor none -no-reboot \
    -kernel ssc-trial/Image "${drives[@]}" </dev/null 2>&1 | tee "$log"
grep -Fq 'UFS-TRIAL REJECT LUN 0 geometry' "$log"
grep -Fq 'Power down' "$log"
if grep -Eq 'Kernel panic|BUG:|Oops:|UFS-TRIAL ACCEPT|Salami (SEE|SSC)' "$log"; then
    echo "Unexpected SSC or boot behavior on a non-Salami machine" >&2
    exit 1
fi
echo "QEMU non-Salami boot and UFS rejection passed"
