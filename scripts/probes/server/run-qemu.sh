#!/usr/bin/env bash
# Run the eight server checks on a disposable copy of the actual Phosh release.
set -euo pipefail
umask 077
[[ $EUID == 0 && $# == 2 ]] || { echo "Usage as root: $0 SERVER_PHOSH_BUILD NEW_OUTPUT" >&2; exit 2; }
build=$(realpath -e "$1")
out=$(realpath -m "$2")
here=$(cd "$(dirname "$0")" && pwd)
release=$(<"$build/work/kernel-build/include/config/kernel.release")
[[ $release == 7.3.5-salami-phosh*-server && $out != *,* ]]
mkdir "$out"
art=$build/artifacts
(cd "$art" && sha256sum --strict --quiet -c SHA256SUMS)
test -s "$art/server-packages.tsv"
kernel=$build/work/kernel-build/arch/arm64/boot/Image
cmp "$art/kernel.config" "$build/work/kernel-build/.config"
cmp "$art/boot-phosh-usb.img" "$build/work/kernel-package/boot.img"
# The Android v4 boot payload starts one 4 KiB page into boot.img.
cmp -n "$(stat -c %s "$kernel")" "$kernel" "$art/boot-phosh-usb.img" 0 4096
root=$out/root
mkdir "$root"
tar --xattrs --xattrs-include='*' --acls --numeric-owner -xpf "$art/rootfs.tar.xz" -C "$root"
cmp "$root/boot/boot.img-$release" "$art/boot-phosh-usb.img"
cmp "$root/boot/config-$release" "$art/kernel.config"
install -Dm755 "$here/guest.sh" "$root/usr/local/sbin/salami-server-test"
install -Dm755 "$here/../docker-nat/verify-rules.sh" "$root/usr/local/sbin/salami-netfilter-transactions"
install -Dm755 "$build/work/initramfs/busybox" "$root/opt/test/busybox"
install -Dm644 "$here/direct-io.py" "$root/opt/test/direct-io.py"
install -Dm644 "$here/kernel-checks.sh" "$root/opt/test/kernel-checks.sh"
install -Dm644 "$here/container-network.sh" "$root/opt/test/container-network.sh"
install -Dm755 "$here/check-docker-netns.sh" "$root/opt/test/check-docker-netns.sh"
sha256sum "$kernel" "$art/rootfs.tar.xz" "$build/work/initramfs/busybox" \
    "$here/"{run-qemu.sh,guest.sh,kernel-checks.sh,container-network.sh,check-docker-netns.sh,direct-io.py} \
    "$here/../docker-nat/verify-rules.sh" > "$out/inputs.sha256"
cat > "$root/etc/systemd/system/salami-server-test.service" <<'UNIT'
[Unit]
Description=Salami isolated server smoke tests
After=local-fs.target network.target docker.service cockpit.socket swap.target
[Service]
Type=oneshot
TimeoutStartSec=720
ExecStart=/usr/local/sbin/salami-server-test
ExecStopPost=/usr/bin/systemctl --no-block poweroff
StandardOutput=tty
StandardError=inherit
TTYPath=/dev/ttyAMA0
UNIT
ln -s ../salami-server-test.service "$root/etc/systemd/system/multi-user.target.wants/salami-server-test.service"
systemctl --root="$root" set-default multi-user.target
systemctl --root="$root" mask serial-getty@ttyAMA0.service
truncate -s 8G "$out/usb.img"
sfdisk --no-reread --no-tell-kernel "$out/usb.img" <<'GPT'
label: gpt
unit: sectors

start=2048, size=16773120, type=linux, name="salami_phosh_usb"
GPT
mke2fs -q -t ext4 -F -b 4096 -d "$root" -E offset=1048576 "$out/usb.img" 2096640
truncate -s 64M "$out/io.img"
timeout -k 5 900 qemu-system-aarch64 \
    -machine virt,gic-version=3 -cpu cortex-a72 -smp 4 -m 3072 \
    -kernel "$kernel" -nodefaults -nic none -display none -serial stdio -no-reboot \
    -drive "if=none,id=io,file=$out/io.img,format=raw,snapshot=on" \
    -device virtio-blk-device,drive=io,serial=salami-server-test \
    -drive "if=none,id=usb,file=$out/usb.img,format=raw,snapshot=on" \
    -device qemu-xhci,id=xhci -device usb-storage,bus=xhci.0,drive=usb \
    </dev/null 2>&1 | tr -d '\r' > "$out/serial.log"
grep 'SALAMI_SERVER_' "$out/serial.log"
for i in {1..8}; do
    grep -q "^SALAMI_SERVER_PASS $i " "$out/serial.log"
done
grep -Fxq SALAMI_SERVER_ALL_PASS "$out/serial.log"
if grep -q '^nfs-kernel-server[[:space:]]' "$art/packages.tsv"; then
    grep -Fxq SALAMI_NFS_V4_PASS "$out/serial.log"
fi
grep -Fq 'DOCKER_PRIVATE_PASS Buildx Compose DNS IPv4 IPv6 MASQUERADE DNAT' "$out/serial.log"
grep -Fxq 'temporary ZRAM device removed' "$out/serial.log"
grep -Fq 'reboot: Power down' "$out/serial.log"
sha256sum --strict --quiet -c "$out/inputs.sha256"
