#!/usr/bin/env bash
set -euo pipefail
umask 077

here=$(cd -- "$(dirname -- "$0")" && pwd)
project=${here%/build/voice-20261206-dci/voice-ram}
voice=$(tr -d '\r' < "$here/../phosh-voice-build-dir.txt")
radio=$(tr -d '\r' < "$here/../voice-radio-trial-wsl-dir.txt")
[[ $radio == /opt/salami-build/salami-voice-radio-trial.* ]]
if [[ ${SALAMI_VOICE_RAM_PUBLISHED:-0} == 1 ]]; then
    voice=$(<"$here/../normal-duplex-20261206/build-directory.txt")
    [[ $voice =~ ^/opt/salami-build/phosh-adsp-voice-[0-9]{8}T[0-9]{6}Z$ ]]
    cmp "$here/../normal-duplex-20261206/SOURCES.txt" "$voice/artifacts/SOURCES.txt"
    radio=$voice
fi
output_record=$here/voice-ram-output-path.txt
if [[ ${1:-} == --observe || ${1:-} == --observe-systemd || ${1:-} == --field-return || ${1:-} == --wait-lte ]]; then
    output_record=$here/voice-ram-observe-output-path.txt
fi
if [[ ${SALAMI_TEST_CARRIER_CALL:-0} == 1 ]]; then
    output_record=$here/voice-ram-carrier-output-path.txt
elif [[ ${SALAMI_TEST_CARRIER_CALL:-0} == selected ]]; then
    output_record=$here/voice-ram-selected-output-path.txt
fi
out=$(tr -d '\r' < "$output_record")
[[ $voice == /opt/salami-build/phosh-adsp-voice-* ]]
[[ $out == /dev/shm/phb110-voice-ram-* || $out == "$here/"phb110-voice-ram-* ]]
[[ $(realpath -e -- "$out") == "$out" ]]
(cd "$out" && sha256sum --check --strict SHA256SUMS)
if [[ -f $out/voice-tx-module.sha256 ]]; then
    export SALAMI_VOICE_TX_MANIFEST=$out/voice-tx-module.sha256
fi
stock=$project/build/device-backups/PHB110-boot-gpt-20261203T013611Z/gpt
scratch=$(mktemp -d /dev/shm/salami-voice-ram-qa.XXXXXXXX)
cleanup() {
    if mountpoint -q "$scratch"; then umount "$scratch"; fi
    rmdir -- "$scratch"
}
trap cleanup EXIT
mount -t tmpfs -o mode=0700,size=512m tmpfs "$scratch"
root=$scratch/root
mkdir -p "$root"/{bin,dev,etc,proc,run,sbin,sys,usr/lib}
ln -s usr/lib "$root/lib"
install -m 755 "$voice/work/initramfs/busybox" "$root/bin/busybox"
ln -s busybox "$root/bin/sh"
cat > "$root/sbin/init" <<'INIT'
#!/bin/sh
set -eu
bb=/bin/busybox
trap '"$bb" poweroff -f' EXIT
$bb grep -Eq '^overlay / overlay rw[, ]' /proc/mounts
$bb grep -Eq '^/dev/[^ ]+ /run/salami-voice-ram/lower ext4 ro[, ]' /proc/mounts
$bb grep -Eq '^tmpfs /run tmpfs rw[, ]' /proc/mounts
for record in /run/luns/[0-5]; do
    disk=$($bb cat "$record")
    test "$("$bb" blockdev --getro "/dev/$disk")" = 1
done
printf '%s\n' overlay-write >/etc/voice-ram-proof
test -f /run/salami-voice-ram/upper/etc/voice-ram-proof
test ! -e /run/salami-voice-ram/lower/etc/voice-ram-proof
test -f /run/salami-voice-ram/boot-id
test -x /usr/lib/salami/check-ims
test -x /usr/lib/salami/voice-audio
test -x /usr/bin/amixer
test -x /usr/sbin/alsactl
test -s /usr/lib/firmware/qcom/sm8550/salamisnd-tplg.bin
test -s /usr/lib/firmware/qcom/sm8550/salami/vcpm-cal-400c.bin
test -s /usr/lib/firmware/qcom/sm8550/salami/vcpm-cal-400d.bin
test -e /etc/systemd/system/timers.target.wants/salami-voice-ram-return.timer
if test -e /etc/expect-ims-boot-observer; then
    test -s /usr/lib/salami/dcm-qrtr-observe.so
    test -x /usr/lib/salami/observe-ims-boot
    test -e /etc/systemd/system/ModemManager.service.wants/salami-ims-boot-observe.service
    "$bb" grep -Fxq 'Environment=LD_PRELOAD=/usr/lib/salami/dcm-qrtr-observe.so' \
        /etc/systemd/system/81voltd.service.d/90-salami-ims-observe.conf
    "$bb" sha256sum -c /etc/expect-ims-boot-observer
    echo 'VOICE_RAM_QEMU: cold IMS observer and DCM instrumentation are present in the overlay'
fi
for name in snd-q6apm q6prm q6apm-dai q6apm-lpass-dais q6usb snd-soc-sc8280xp; do
    "$bb" modprobe "$name"
    "$bb" grep -Eq "^$(printf %s "$name" | "$bb" tr - _) " /proc/modules
done
echo 'VOICE_RAM_QEMU: writable tmpfs overlay and six voice modules verified'
INIT
chmod 755 "$root/sbin/init"
if [[ ${1:-} == --observe ]]; then
    ims_program=$project/scripts/check-salami-ims.py
    if [[ ${SALAMI_VOICE_RAM_PUBLISHED:-0} == 1 ]]; then ims_program=$voice/work/rootfs/usr/lib/salami/check-ims; fi
    probe=$(sha256sum -- "$ims_program")
    printf '%s  /usr/lib/salami/check-ims\n' "${probe%% *}" > "$root/etc/expect-ims-boot-observer"
fi

names=(sda sdb sdc sdd sde sdf)
drives=()
for lun in 0 1 2 3 4 5; do
    read -r id sectors primary backup backup_count rest < <(sed -n "$((lun + 1))p" "$out/ufs-layout")
    [[ $id == "$lun" && $sectors =~ ^[0-9]+$ && $backup =~ ^[0-9]+$ ]]
    image=$scratch/lun$lun.img
    name=${names[lun]}
    truncate -s "$((sectors * 512))" "$image"
    dd if="$stock/$name-gpt-primary.bin" of="$image" bs=4096 conv=notrunc status=none
    dd if="$stock/$name-gpt-backup.bin" of="$image" bs=4096 seek="$backup" conv=notrunc status=none
    drives+=(-drive "if=none,id=lun$lun,format=raw,file=$image" -device
             "virtio-blk-device,drive=lun$lun,serial=salami-qemu-lun$lun,logical_block_size=4096,physical_block_size=4096")
done

sparse_digests() {
    python3 - "$scratch" <<'PY'
import errno
import hashlib
import os
from pathlib import Path
import struct
import sys

for path in sorted(Path(sys.argv[1]).glob('lun?.img')):
    digest = hashlib.sha256()
    with path.open('rb', buffering=0) as file:
        fd = file.fileno()
        size = os.fstat(fd).st_size
        digest.update(struct.pack('<Q', size))
        last = 0
        while last < size:
            try:
                start = os.lseek(fd, last, os.SEEK_DATA)
            except OSError as err:
                if err.errno == errno.ENXIO:
                    break
                raise
            last = os.lseek(fd, start, os.SEEK_HOLE)
            digest.update(struct.pack('<QQ', start, last))
            os.lseek(fd, start, os.SEEK_SET)
            remaining = last - start
            while remaining:
                block = os.read(fd, min(remaining, 1 << 20))
                assert block
                digest.update(block)
                remaining -= len(block)
    print(digest.hexdigest(), path.name)
PY
}

run_qemu() {
    local label=$1 expected=$2 seconds=${3:-180} log_name=${4:-$1} root_blocks=${5:-16384}
    printf '%s\n' "$label" > "$root/etc/salami-userdata-build"
    mke2fs -q -F -t ext4 -b 4096 -E offset="$((4234843 * 4096))",nodiscard -d "$root" "$scratch/lun0.img" "$root_blocks"
    sparse_digests > "$scratch/before.txt"
    timeout --kill-after=5s "${seconds}s" qemu-system-aarch64 -machine virt -cpu cortex-a72 -m 768 -smp 2 \
        -kernel "$out/Image-voice-ram" -nographic -serial stdio -monitor none -nic none -no-reboot \
        "${drives[@]}" > "$out/$log_name-qemu.txt" 2>&1
    sparse_digests > "$scratch/after.txt"
    cmp "$scratch/before.txt" "$scratch/after.txt"
    grep -F "$expected" "$out/$log_name-qemu.txt"
    printf 'All six sparse block images unchanged in %s\n' "$label"
}

if [[ ${1:-} == --watchdog || ${1:-} == --ims || ${1:-} == --observe-systemd || ${1:-} == --field-return || ${1:-} == --wait-lte ]]; then
    if [[ $1 == --wait-lte ]]; then
        SALAMI_TEST_WAIT_LTE=1 bash "$here/stage-watchdog-qemu-root.sh" "$radio/work/rootfs" "$root" --observe-systemd
    else
        bash "$here/stage-watchdog-qemu-root.sh" "$radio/work/rootfs" "$root" "$1"
    fi
    log_name=watchdog
    expected='VOICE_RAM_QEMU: real systemd armed the 180-second return timer'
    blocks=16384
    if [[ $1 == --ims ]]; then
        log_name=ims-timed
        expected='VOICE_RAM_IMS_QEMU: automatic recovery restored the original disabled state'
        blocks=32768
    fi
    if [[ $1 == --observe-systemd ]]; then
        log_name=observe-systemd
        expected='IMS_QEMU_PROBE: --settings'
    fi
    if [[ $1 == --field-return ]]; then
        log_name=field-timed-return
        expected='sysrq: Resetting'
        if [[ ${SALAMI_TEST_RETRY_FLOW:-0} == 1 ]]; then
            log_name=field-retry-flow
            expected='FIELD_RETRY_QEMU: one IMS connection requested and failure cause captured'
            blocks=32768
        fi
    fi
    if [[ $1 == --wait-lte ]]; then
        log_name=wait-lte
        expected='VOLTE_WAIT: QRTR modem is registered and stable'
    fi
    run_qemu phb110-ubuntu-userdata-20261205T050700Z "$expected" 300 "$log_name" "$blocks"
    grep -Ei 'reboot: Restarting system|reboot: machine restart|sysrq: Resetting' "$out/$log_name-qemu.txt"
    if [[ $1 == --observe-systemd || $1 == --wait-lte ]]; then
        grep -F 'IMS_QEMU_PROBE: --watch 40 --pdp --block' "$out/$log_name-qemu.txt"
        grep -F 'DCM-TRACE publish service=770 version=1 instance=0 result=0' "$out/$log_name-qemu.txt"
    fi
    if [[ $1 == --field-return ]]; then
        grep -F 'FIELD_RETURN: guarded warm reset armed' "$out/$log_name-qemu.txt"
        if [[ ${SALAMI_TEST_CARRIER_CALL:-0} != 0 ]]; then
            grep -F 'CARRIER_QEMU: pinned dial candidate, selected number and passive observer verified' "$out/$log_name-qemu.txt"
        fi
    fi
else
    run_qemu unrelated-build 'VOICE-RAM REJECT installed Ubuntu build'
    run_qemu phb110-ubuntu-userdata-20261205T050700Z 'VOICE_RAM_QEMU: writable tmpfs overlay and six voice modules verified'
    if [[ ${1:-} == --observe ]]; then
        grep -F 'VOICE_RAM_QEMU: cold IMS observer and DCM instrumentation are present in the overlay' \
            "$out/phb110-ubuntu-userdata-20261205T050700Z-qemu.txt"
    fi
fi
