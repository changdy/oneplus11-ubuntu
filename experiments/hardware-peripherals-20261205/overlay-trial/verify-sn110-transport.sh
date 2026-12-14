set -euo pipefail
here=$(cd -- "$(dirname -- "$0")" && pwd)
modules=${1:-$here/transport-v3}
log=$(realpath -m "${2:-$modules/qemu-sn110-transport.log}")
mode=${3:-transport}
case "$mode" in transport|probe) ;; *) exit 2;; esac
work=$(mktemp -d /tmp/salami-sn110-transport.XXXXXXXX)
trap 'rm -rf -- "$work"' EXIT
base=/opt/salami-build/phosh-adsp-numeric-ssh-20261204T145126Z/work
out=$base/kernel-build
root=$work/root
mkdir -p "$work/module" "$root"/{bin,dev,etc,nci,proc,run,sbin,sys}

cp "$here/sn110-test-adapter.c" "$work/module/"
printf 'obj-m := sn110_test_adapter.o\nsn110_test_adapter-y := sn110-test-adapter.o\n' > "$work/module/Makefile"
make -s -C "$base/kernel" O="$out" M="$work/module" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- modules
install -m 755 "$base/initramfs/busybox" "$root/bin/busybox"
for program in mount insmod rmmod poweroff sleep grep dmesg cat mktemp readlink tr rm awk; do
    ln -s busybox "$root/bin/$program"
done
install -m 644 "$out/net/rfkill/rfkill.ko" "$out/net/nfc/nfc.ko" "$out/net/nfc/nci/nci.ko" \
    "$work/module/sn110_test_adapter.ko" "$modules/nxp-nci.ko" "$modules/nxp-nci_i2c.ko" "$root/nci/"
if [ -f "$modules/nci.ko" ]; then
    install -m 644 "$modules/nci.ko" "$root/nci/nci.ko"
fi
bash "$here/stage-nfctool.sh" "$root" "$work"
install -m 755 "$here/sn110-$mode-init.sh" "$root/sbin/init"
if [ "$mode" = probe ]; then
    repo=${here%/build/hardware-peripherals-20261205/overlay-trial}
    install -m 644 "$repo/scripts/initramfs/nfc-probe-controller.sh" "$root/nci/"
fi
printf 'Salami SN110T transport QEMU fixture\n' > "$root/etc/salami-phosh-release"

disk=$work/usb.img
truncate -s 128M "$disk"
sfdisk --quiet --no-reread --no-tell-kernel "$disk" <<'EOF'
label: gpt
unit: sectors

start=2048, size=258048, type=linux, name="salami_phosh_usb"
EOF
mke2fs -q -t ext4 -F -b 4096 -d "$root" -E offset=1048576 "$disk" 32256
timeout --kill-after=3s 140s qemu-system-aarch64 -machine virt -cpu cortex-a72 -m 768 -smp 2 \
    -kernel "$out/arch/arm64/boot/Image" \
    -device qemu-xhci,id=xhci -drive if=none,id=rootusb,format=raw,file="$disk" \
    -device usb-storage,bus=xhci.0,drive=rootusb -nographic -serial stdio -monitor none -nic none -no-reboot \
    > "$log" 2>&1
if [ "$mode" = probe ]; then
    grep -aE 'NCI controller|NFC |SALAMI_NFC_PROBE_QEMU' "$log"
    grep -aFq SALAMI_NFC_PROBE_QEMU_PASS "$log"
else
    grep -Ea 'NXP (begin|.*VEN=|fault-disable duration)|IRQ masked after I2C read error|wait_for_completion_interruptible_timeout|SALAMI_SN110_TRANSPORT_QEMU' "$log"
    grep -aFq SALAMI_SN110_TRANSPORT_QEMU_PASS "$log"
    awk '/NXP begin unload-active/ { unload = 1 }
         unload && /wait_for_completion_interruptible_timeout/ { exit 1 }' "$log"
    if [ -f "$modules/nci.ko" ]; then
        awk -F= '/NXP fault-disable duration-ms=/ { measured = 1; if ($NF + 0 >= 2500) failed = 1 }
                /wait_for_completion_interruptible_timeout/ { failed = 1 }
                END { exit (!measured || failed) }' "$log"
    fi
fi
