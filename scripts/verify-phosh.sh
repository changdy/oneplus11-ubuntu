#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 2 || $EUID != 0 ]]; then
    echo 'Usage (as root): verify-phosh.sh PHOSH_BUILD_DIRECTORY EXISTING_LOG_DIRECTORY' >&2
    exit 2
fi
if [[ $(uname -m) != aarch64 ]] && ! grep -q '^flags:.*F' /proc/sys/fs/binfmt_misc/qemu-aarch64; then
    echo 'Enable qemu-aarch64 binfmt_misc with the F flag before verifying the ARM64 rootfs.' >&2
    exit 2
fi

output=$(realpath -e -- "$1")
destination=$(realpath -e -- "$2")
archive=$output/artifacts/rootfs.tar.xz
kernel=$output/work/kernel-build/arch/arm64/boot/Image
test -f "$archive"
test -f "$kernel"
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
root=$scratch/root
disk=$scratch/test-usb.img
log=$destination/qemu-systemd.txt

mkdir "$root"
tar --xattrs --xattrs-include='*' --acls --numeric-owner -xpf "$archive" -C "$root"
chroot "$root" dpkg --print-architecture | tee "$destination/arm64-smoke.txt"
chroot "$root" /usr/libexec/phosh --version | tee -a "$destination/arm64-smoke.txt"
chroot "$root" phoc --version | tee -a "$destination/arm64-smoke.txt"
systemctl --root="$root" is-enabled greetd.service | tee -a "$destination/arm64-smoke.txt"
systemctl --root="$root" get-default | tee -a "$destination/arm64-smoke.txt"

# This disk exists only inside the emulator. Use the same name that /init looks for.
truncate -s 8G "$disk"
sfdisk --no-reread --no-tell-kernel "$disk" <<'EOF'
label: gpt
unit: sectors

start=2048, size=16773120, type=linux, name="salami_phosh_usb"
EOF
mke2fs -q -t ext4 -F -b 4096 -d "$root" -E offset=1048576 "$disk" 2096640

timeout --kill-after=5s 210s qemu-system-aarch64 \
    -machine virt -cpu cortex-a72 -m 2048 -smp 2 \
    -kernel "$kernel" -nographic -serial stdio -monitor none -nic none -no-reboot \
    -device qemu-xhci,id=xhci \
    -drive if=none,id=rootusb,format=raw,file="$disk" \
    -device usb-storage,bus=xhci.0,drive=rootusb > "$log" 2>&1 &
guest=$!
for attempt in $(seq 105); do
    if grep -q 'salami: switching to .*salami_phosh_usb' "$log" &&
        grep -Eq 'Reached target .*Graphical Interface|salami-phosh login:' "$log"; then
        kill -TERM "$guest" 2>/dev/null || true
        wait "$guest" || true
        grep -E 'salami: switching to|Welcome to|Reached target .*Graphical Interface|salami-phosh login:' "$log"
        exit 0
    fi
    kill -0 "$guest" 2>/dev/null || break
    sleep 2
done
wait "$guest" || true
tail -60 "$log" >&2
exit 1
