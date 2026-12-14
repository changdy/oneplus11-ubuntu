#!/usr/bin/env bash
set -euo pipefail

qemu_work=$(realpath -e -- "${1:?QEMU build directory with a bootstrapped root/}")
image=$(realpath -e -- "${2:?unappended ARM64 kernel Image}")
package=$(realpath -e -- "${3:?matching linux-image package}")
out=$(mktemp -d "$qemu_work/boot.XXXXXXXX")
here=$(cd -- "$(dirname -- "$0")" && pwd)
printf 'QEMU output: %s\n' "$out"

release=$(dpkg-deb -f "$package" Package)
release=${release#linux-image-}
dpkg-deb -x "$package" "$out/package"
test -d "$out/package/lib/modules/$release"
mkdir "$out/root"
cp -a "$qemu_work/root/." "$out/root/"
mkdir -p "$out/root/usr/lib/modules"
cp -a "$out/package/lib/modules/." "$out/root/usr/lib/modules/"
depmod -b "$out/root" "$release"
rm -f -- "$out/root/sbin/init"
install -D -m 755 "$here/qemu-guest.sh" "$out/root/sbin/init"
install -D -m 755 "$here/verify-rules.sh" "$out/root/usr/local/sbin/salami-netfilter-transactions"
printf '%s\n' 'Salami Docker NAT QEMU fixture' > "$out/root/etc/salami-phosh-release"

truncate -s 2G "$out/root.img"
sfdisk --no-reread --no-tell-kernel "$out/root.img" <<'GPT'
label: gpt
unit: sectors

start=2048, size=4190208, type=linux, name="salami_phosh_usb"
GPT
mkfs.ext4 -q -F -b 4096 -d "$out/root" -E offset=1048576 "$out/root.img" 523776
timeout 420 qemu-system-aarch64 -M virt,gic-version=3 -cpu cortex-a72 -smp 4 -m 2048 \
    -nodefaults -nic none -display none -serial stdio -no-reboot \
    -kernel "$image" \
    -drive "if=none,file=$out/root.img,format=raw,snapshot=on,id=rootusb" \
    -device qemu-xhci,id=xhci -device usb-storage,bus=xhci.0,drive=rootusb \
    </dev/null 2>&1 | tr -d '\r' | tee "$out/serial.log"
grep -Fxq SALAMI_DOCKER_NAT_PASS "$out/serial.log"
