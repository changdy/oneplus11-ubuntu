#!/bin/bash
set -euo pipefail
umask 077
image=/opt/salami-build/boot-repro-20261213/rebuild1
o=$PWD/$1
cd "$o"
mkdir -p root/{bin,proc,sys,dev}
(cd root; cpio --quiet -id bin/busybox bin/sh < "$image/fixed.cpio")
cp mod/phb110_usb_trial.ko root/
cat > root/init <<'GUEST'
#!/bin/sh
export PATH=/bin
/bin/busybox --install -s /bin
mount -t proc proc /proc
mount -t sysfs sys /sys
mount -t devtmpfs dev /dev
exec </dev/console >/dev/console 2>&1
sha256sum /sys/kernel/notes /phb110_usb_trial.ko
if insmod /phb110_usb_trial.ko; then
 echo UNEXPECTED_SUCCESS
else
 echo UDC_PROBE_REJECTED
fi
poweroff -f
GUEST
chmod 755 root/init
(cd root; find . | LC_ALL=C sort | cpio -o -H newc --quiet | gzip -n > ../test.cpio.gz)
python3 - "$image/image-kernel-build-upper" <<'PY'
from pathlib import Path
import sys
p=Path(sys.argv[1])
k=(p/'arch/arm64/boot/Image').read_bytes()
stock=(p/'usr/initramfs_inc_data').read_bytes()
test=Path('test.cpio.gz').read_bytes()
assert k.count(stock)==1 and len(test)<len(stock)
Path('qemu-kernel').write_bytes(k.replace(stock,test.ljust(len(stock),b'\0')))
PY
timeout 50 qemu-system-aarch64 -machine virt -cpu cortex-a72 -smp 2 -m 1024 -nodefaults -nic none -display none -monitor none -serial stdio -no-reboot -kernel qemu-kernel > qemu.log 2>&1
grep -E 'Power down|UDC_PROBE|phb110|kernel/notes|insmod:' qemu.log
grep -q 'No such device' qemu.log
grep -q 'UDC_PROBE_REJECTED' qemu.log
grep -q 'Power down' qemu.log
grep -q '27ffc4426d6d835b1b5eefed88942f827b15e3239f1eb6652fc42dd916d14395' qemu.log
if grep -Eq 'WARNING: CPU|Kernel panic|Oops:|Unknown symbol|UNEXPECTED_SUCCESS' qemu.log; then exit 1; fi
