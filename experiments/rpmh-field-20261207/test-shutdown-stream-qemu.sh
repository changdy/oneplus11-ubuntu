#!/usr/bin/env bash
set -euo pipefail
umask 077

field=$(cd -- "$(dirname -- "$0")" && pwd)
base=/opt/salami-build/phosh-adsp-numeric-ssh-20261204T145126Z/work
kernel=$base/kernel-build/arch/arm64/boot/Image
scratch=$(mktemp -d /opt/salami-build/shutdown-stream-qemu.XXXXXXXX)
root=$scratch/root
disk=$scratch/fixture.img
qemu=
cleanup() {
    if [[ -n $qemu ]]; then kill "$qemu" 2>/dev/null || :; wait "$qemu" 2>/dev/null || :; fi
    if mountpoint -q "$root"; then umount "$root"; fi
    rm -rf -- "$scratch"
}
trap cleanup EXIT
mkdir "$scratch/"{root,upper,work}
mount -t overlay -o "lowerdir=$base/rootfs,upperdir=$scratch/upper,workdir=$scratch/work" overlay "$root"
bin=$root/usr/local/libexec
units=$root/etc/systemd/system
install -D -m 0755 "$field/stream-salami-shutdown-kmsg.py" "$bin/stream-salami-shutdown-kmsg"

cat > "$bin/salami-fixture-start-stream" <<'GUEST'
#!/bin/sh
set -eu
set -- $(ls /sys/class/net | grep -v '^lo$')
test "$#" = 1
nic=$1
ip link set dev "$nic" up
ip address add 10.0.2.15/24 dev "$nic"
build=rpmh-ram-20261207T143225Z
mkdir -p /run/salami-userdata-trial
printf '%s\n' "$build" >/run/salami-userdata-trial/boot-id
exec /usr/local/libexec/stream-salami-shutdown-kmsg \
    --build "$build" --interface "$nic" --listen 10.0.2.15 --peer 10.0.2.2
GUEST

cat > "$bin/salami-fixture-stop-modem" <<'GUEST'
#!/bin/sh
set -eu
test "$(systemctl show salami-fixture-ssh.service -p ActiveState --value)" = inactive
printf '<6>%s\n' 'ipa 3f40000.ipa: received modem stopping event' >/dev/kmsg
printf '<6>%s\n' 'SALAMI_UNRELATED_LOG_MUST_NOT_REACH_HOST' >/dev/kmsg
printf '<4>%s\n' 'ipa 3f40000.ipa: GSI command stalled: fixture after SSH stopped' >/dev/kmsg
printf '<4>%s\n' 'ipa 3f40000.ipa: GSI command IRQ: fixture' >/dev/kmsg
sleep 2
GUEST
chmod 0755 "$bin/"salami-fixture-{start-stream,stop-modem}

cat > "$units/salami-fixture.target" <<'UNIT'
[Unit]
Description=Kernel message relay shutdown regression
Wants=salami-fixture-poweroff.service
UNIT
ln -sfn salami-fixture.target "$units/default.target"
ln -sfn /dev/null "$units/systemd-udev-trigger.service"
ln -sfn /dev/null "$units/ldconfig.service"

cat > "$units/salami-fixture-stream.service" <<'UNIT'
[Unit]
Description=Kernel message relay
DefaultDependencies=no
After=sysinit.target
[Service]
Type=exec
ExecStart=/usr/local/libexec/salami-fixture-start-stream
UNIT

cat > "$units/salami-fixture-ssh.service" <<'UNIT'
[Unit]
Description=SSH stop job fixture
[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/bin/true
UNIT

cat > "$units/salami-fixture-rmtfs.service" <<'UNIT'
[Unit]
Description=Modem stop job fixture
Before=salami-fixture-ssh.service
[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/bin/true
ExecStop=/usr/local/libexec/salami-fixture-stop-modem
UNIT

cat > "$units/salami-fixture-poweroff.service" <<'UNIT'
[Unit]
Description=Schedule fixture poweroff
Requires=salami-fixture-stream.service salami-fixture-rmtfs.service salami-fixture-ssh.service
After=salami-fixture-stream.service salami-fixture-rmtfs.service salami-fixture-ssh.service
[Service]
Type=oneshot
ExecStart=/usr/bin/sleep 8
ExecStartPost=/usr/bin/systemctl --no-block poweroff
UNIT
chmod 0644 "$units/"salami-fixture*.service "$units/salami-fixture.target"

truncate -s 5G "$disk"
sfdisk --no-reread --no-tell-kernel "$disk" <<'GPT'
label: gpt
unit: sectors
start=2048, size=10481664, type=linux, name="salami_phosh_usb"
GPT
mke2fs -q -t ext4 -F -b 4096 -d "$root" -E offset=1048576 "$disk" 1310208
umount "$root"

console=$field/shutdown-stream-qemu-console.txt
received=$field/shutdown-stream-qemu-received.txt
timeout --kill-after=5s 150s qemu-system-aarch64 -machine virt -cpu cortex-a72 -m 2048 -smp 2 \
    -kernel "$kernel" -nographic -serial stdio -monitor none -no-reboot -snapshot \
    -netdev user,id=testnet,restrict=on,hostfwd=tcp:127.0.0.1:17742-10.0.2.15:17742 \
    -device virtio-net-device,netdev=testnet \
    -device qemu-xhci,id=xhci -drive if=none,id=rootusb,format=raw,file="$disk" \
    -device usb-storage,bus=xhci.0,drive=rootusb > "$console" 2>&1 &
qemu=$!

python3 - "$received" "$qemu" <<'HOST'
import os
from pathlib import Path
import socket
import sys
import time

output, pid = Path(sys.argv[1]), int(sys.argv[2])
header = b'Salami shutdown log rpmh-ram-20261207T143225Z\n'
deadline = time.monotonic() + 125
while time.monotonic() < deadline:
    os.kill(pid, 0)
    try:
        with socket.create_connection(('127.0.0.1', 17742), timeout=2) as sock:
            with sock.makefile('rb') as stream:
                if stream.readline() != header:
                    time.sleep(.3)
                    continue
                sock.settimeout(45)
                captured = header + stream.read()
        break
    except (ConnectionRefusedError, ConnectionResetError, TimeoutError):
        time.sleep(.5)
else:
    raise SystemExit('No kernel relay ready in QEMU')

output.write_bytes(captured)
assert b'GSI command stalled: fixture after SSH stopped' in captured
assert b'GSI command IRQ: fixture' in captured
assert b'received modem stopping event' in captured
assert b'SALAMI_UNRELATED_LOG_MUST_NOT_REACH_HOST' not in captured
print(captured.decode('utf-8'), end='')
HOST

wait "$qemu"
qemu=
grep -F 'reboot: Power down' "$console"
