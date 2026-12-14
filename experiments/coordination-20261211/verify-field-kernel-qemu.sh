#!/usr/bin/env bash
set -euo pipefail
umask 077

if [[ $# -lt 3 || $# -gt 5 || ($# == 5 && $5 != poweroff) ]]; then
    echo 'Usage: verify-field-kernel-qemu.sh PHOSH_BUILD RAM_ARTIFACTS NEW_EVIDENCE_DIRECTORY [QEMU_ROOT [poweroff]]' >&2
    exit 2
fi
here=$(cd -- "$(dirname -- "$0")" && pwd)
busybox=$(realpath -e -- "$1/work/initramfs/busybox")
art=$(realpath -e -- "$2")
out=$(realpath -m -- "$3")
(cd "$art" && sha256sum --strict -c SHA256SUMS)
mkdir -m 0700 "$out"
scratch=$(mktemp -d "$(dirname -- "$out")/field-qemu.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
root=$scratch/root
fixture_size=$((48 * 1024 * 1024))
memory=1536
deadline=180
kernel_args='console=ttyAMA0'
if [[ $# -ge 4 ]]; then
    fixture=$(realpath -e -- "$4")
    mkdir "$root"
    cp -a --reflink=auto "$fixture/." "$root/"
    rm -f -- "$root/sbin/init"
    memory=2048
else
    mkdir -p "$root/"{bin,dev,etc,proc,run,sbin,sys,usr/lib}
    ln -s usr/lib "$root/lib"
    install -m 0755 "$busybox" "$root/bin/busybox"
    ln -s busybox "$root/bin/sh"
fi
if [[ $# == 4 ]]; then
    test -x "$fixture/usr/bin/dockerd"
    docker_tests=$here/../docker-nat-20261211
    install -D -m 0755 "$docker_tests/verify-rules.sh" "$root/usr/local/sbin/salami-netfilter-transactions"
    # The field initramfs has mounted /run and placed the trial marker there.
    mount_run='mount -t tmpfs -o mode=0755 tmpfs /run'
    stock_docker_config="echo '{}' > /run/docker.json"
    [[ $(grep -Fxc "$mount_run" "$docker_tests/qemu-guest.sh") == 1 &&
       $(grep -Fxc "$stock_docker_config" "$docker_tests/qemu-guest.sh") == 1 ]]
    # The disposable Docker engine needs upperdirs on tmpfs, outside the root overlay.
    sed -e "\|^$mount_run\$|c\test \"\$(findmnt -nro FSTYPE /run)\" = tmpfs" \
        -e "s|^$stock_docker_config\$|echo '{\"data-root\":\"/run/salami-docker-test\"}' > /run/docker.json|" \
        "$docker_tests/qemu-guest.sh" > "$root/usr/local/sbin/salami-field-docker-test"
    chmod 0755 "$root/usr/local/sbin/salami-field-docker-test"
    fixture_size=$((768 * 1024 * 1024))
    deadline=420
elif [[ $# == 5 ]]; then
    [[ $(<"$art/trial-return-action.txt") == poweroff ]]
    test -x "$root/usr/lib/systemd/systemd"
    install -D -m 0755 "$busybox" "$root/bin/busybox"
    touch "$root/etc/salami-poweroff-fixture"
    units=$root/etc/systemd/system
    install -d "$units/salami-rpmh-trial-return.timer.d" "$units/salami-rpmh-trial-return.service.d"
    cat > "$units/salami-poweroff-fixture.target" <<'UNIT'
[Unit]
Description=Salami trial timer validation
Requires=basic.target
After=basic.target
Wants=salami-rpmh-trial-return.timer
UNIT
    cat > "$units/salami-rpmh-trial-return.timer.d/98-qemu.conf" <<'UNIT'
[Timer]
OnBootSec=
OnBootSec=15s
UNIT
    cat > "$units/salami-rpmh-trial-return.service.d/98-qemu.conf" <<'UNIT'
[Service]
ExecStartPre=/usr/bin/echo SALAMI_SYSTEMD_POWER_OFF_TIMER
StandardOutput=journal+console
UNIT
    fixture_size=$((4 * 1024 * 1024 * 1024))
    kernel_args+=' systemd.log_target=console systemd.show_status=yes'
fi
printf '%s\n' phb110-ubuntu-userdata-20261205T050700Z > "$root/etc/salami-userdata-build"
cp "$art/build-id.txt" "$root/etc/expected-build"
if [[ -f $art/trial-return-action.txt ]]; then
    cp "$art/trial-return-action.txt" "$root/etc/expected-return-action"
else
    printf '%s\n' reboot > "$root/etc/expected-return-action"
fi
if [[ -f $art/trial-return-seconds.txt ]]; then
    cp "$art/trial-return-seconds.txt" "$root/etc/expected-return-seconds"
else
    printf '%s\n' 180 > "$root/etc/expected-return-seconds"
fi
if [[ -s $art/voice-overlay.sha256 ]]; then
    cp "$art/voice-overlay.sha256" "$root/etc/expected-voice.sha256"
fi
if grep -Fxq 'CONFIG_NF_TABLES=m' "$art/kernel.config"; then
    touch "$root/etc/expect-netfilter"
fi
cat > "$root/sbin/init" <<'INIT'
#!/bin/sh
set -eu
bb=/bin/busybox
trap '"$bb" poweroff -f' EXIT
for index in 0 1 2 3 4 5; do
    disk=$("$bb" cat "/run/luns/$index")
    test "$("$bb" blockdev --getro "/dev/$disk")" = 1
done
trial=/run/salami-userdata-trial
"$bb" grep -Eq '^overlay / overlay rw[, ]' /proc/mounts
"$bb" grep -Eq "^/dev/[^ ]+ $trial/lower ext4 ro[, ]" /proc/mounts
"$bb" cmp /etc/expected-build "$trial/boot-id"
echo volatile > /etc/salami-upper-test
test -s "$trial/upper/etc/salami-upper-test"
test ! -e "$trial/lower/etc/salami-upper-test"
units=/etc/systemd/system
test -e "$units/timers.target.wants/salami-rpmh-trial-return.timer"
action=$("$bb" cat /etc/expected-return-action)
seconds=$("$bb" cat /etc/expected-return-seconds)
"$bb" grep -Fx "ExecStart=/usr/bin/systemctl --no-block $action" "$units/salami-rpmh-trial-return.service"
"$bb" grep -Fx "ConditionPathExists=$trial/boot-id" "$units/salami-rpmh-trial-return.service"
"$bb" grep -Fx "OnBootSec=${seconds}s" "$units/salami-rpmh-trial-return.timer"
echo "SALAMI_TRIAL_RETURN_ACTION=$action"
if [ -s /etc/expected-voice.sha256 ]; then
    cd /
    "$bb" sha256sum -c /etc/expected-voice.sha256
    "$bb" modprobe snd-q6apm
    "$bb" modprobe q6apm-dai
    "$bb" modprobe q6apm-lpass-dais
    if "$bb" grep -q '  usr/lib/salami/voice-monitor$' /etc/expected-voice.sha256; then
        test -x /usr/lib/salami/voice-monitor
        test -r /usr/lib/systemd/system/salami-voice-router.service
        test ! -L /etc/systemd/system/ModemManager.service.wants/salami-voice-router.service
        echo SALAMI_VOICE_ROUTER_PRESENT_DISABLED
    fi
    echo SALAMI_VOICE_OVERLAY_OK
fi
if [ -f /etc/expect-netfilter ]; then
    "$bb" modprobe nf_tables
    "$bb" modprobe nf_nat
    "$bb" modprobe nft_nat
    echo SALAMI_NETFILTER_MODULES_OK
fi
echo SALAMI_FIELD_RAM_OVERLAY_OK
if [ -x /usr/local/sbin/salami-field-docker-test ]; then
    exec /usr/local/sbin/salami-field-docker-test
fi
if [ -f /etc/salami-poweroff-fixture ]; then
    exec /usr/lib/systemd/systemd --unit=salami-poweroff-fixture.target
fi
INIT
chmod 0755 "$root/sbin/init"

args=()
while read -r lun size primary backup count sha_p sha_b _; do
    disk=$scratch/lun$lun.img
    head="$here/stock-gpt/lun$lun-primary.bin"
    tail="$here/stock-gpt/lun$lun-backup.bin"
    printf '%s  %s\n%s  %s\n' "$sha_p" "$head" "$sha_b" "$tail" | sha256sum --strict -c -
    [[ $(stat -c %s "$head") == "$((primary * 4096))" && $(stat -c %s "$tail") == "$((count * 4096))" ]]
    truncate -s "$((size * 512))" "$disk"
    dd if="$head" of="$disk" bs=4096 conv=notrunc status=none
    dd if="$tail" of="$disk" bs=4096 seek="$backup" conv=notrunc status=none
    args+=(-drive "if=none,id=lun$lun,format=raw,file=$disk" -device
           "virtio-blk-device,drive=lun$lun,serial=salami-qemu-lun$lun,logical_block_size=4096,physical_block_size=4096")
done < "$art/ufs-layout"

fs=$scratch/root.ext4
truncate -s "$fixture_size" "$fs"
mke2fs -q -F -t ext4 -d "$root" "$fs"
dd if="$fs" of="$scratch/lun0.img" bs=4096 seek=4234843 conv=notrunc,sparse status=none
timeout "$deadline" qemu-system-aarch64 -machine virt -cpu cortex-a72 -smp 2 -m "$memory" -display none \
    -serial stdio -no-reboot -nic none -kernel "$art/Image-rpmh-ram" -append "$kernel_args" \
    "${args[@]}" > "$out/qemu.log" 2>&1
grep -F 'SALAMI_FIELD_RAM_OVERLAY_OK' "$out/qemu.log"
[[ $(grep -c 'UFS-TRIAL LUN [0-5] primary+backup matched disk-ro=1' "$out/qemu.log") == 6 ]]
cmp <(dd if="$scratch/lun0.img" bs=4096 skip=4234843 count="$((fixture_size / 4096))" status=none) "$fs"
echo 'QEMU verified six GPT pairs, an exact read-only userdata image, and a writable RAM overlay'
if [[ $# == 4 ]]; then
    grep -F 'SALAMI_DOCKER_NAT_PASS' "$out/qemu.log"
elif [[ $# == 5 ]]; then
    grep -F 'SALAMI_SYSTEMD_POWER_OFF_TIMER' "$out/qemu.log"
    grep -F 'reboot: Power down' "$out/qemu.log"
fi
