set -euo pipefail
src=$(cd -- "$(dirname -- "$0")" && pwd)
work=$(mktemp -d /tmp/salami-qemu-hall.XXXXXXXX)
base=/opt/salami-build/phosh-adsp-numeric-ssh-20261204T145126Z/work
out=$base/kernel-build
dtc=$out/scripts/dtc/dtc
mode=${1:-driver}
ist8801=${SALAMI_IST8801_MODULE:-}
case "$mode" in
    driver|mxm1120|identify) memory=768; cpus=2; limit=90; disk_size=128M; sectors=258048; blocks=32256 ;;
    feedbackd) memory=2048; cpus=4; limit=240; disk_size=8G; sectors=16773120; blocks=2096640 ;;
    *) exit 2 ;;
esac
if [ "$mode" = mxm1120 ]; then
    bash "$src/build-mxm1120.sh"
elif [ "$mode" = identify ]; then
    bash "$src/build-hall-identify.sh"
elif [ -z "$ist8801" ]; then
    bash "$src/../build-hall.sh"
    ist8801=$src/../ist8801-hall-candidate.ko
fi
cp "$src/fixture.c" "$work/"
printf 'obj-m := salami_hall_fixture.o\nsalami_hall_fixture-y := fixture.o\n' > "$work/Makefile"
make -s -C "$base/kernel" O="$out" M="$work" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- modules
aarch64-linux-gnu-gcc -static -O2 -Wall -Wextra -Werror -o "$work/verify-input" "$src/verify-input.c"
aarch64-linux-gnu-gcc -static -O2 -Wall -Wextra -Werror -o "$src/read-chip-id.arm64" "$src/read-chip-id.c"
aarch64-linux-gnu-gcc -static -O2 -Wall -Wextra -Werror \
    -DHALL_OF_NODE='"/sys/firmware/devicetree/base/fixture-hall-i2c"' \
    -o "$work/read-chip-id" "$src/read-chip-id.c"

qemu-system-aarch64 -machine "virt,dumpdtb=$work/base.dtb" -cpu cortex-a72 -m "$memory" -smp "$cpus" -nic none -nographic
"$dtc" -q -I dtb -O dts -o "$work/base.dts" "$work/base.dtb"
python3 - "$work" "$src" "$mode" <<'PY'
from pathlib import Path
import sys

work, source = map(Path, sys.argv[1:3])
base = (work / 'base.dts').read_text()
before, remainder = base.rsplit('};', 1)
assert not remainder.strip()
addition = (source / ('fixture-identify.dtsi' if sys.argv[3] == 'identify' else 'fixture.dtsi')).read_text()
(work / 'test.dts').write_text(f'{before}{addition}}};\n')
PY
"$dtc" -q -I dts -O dtb -o "$work/test.dtb" "$work/test.dts"

mkdir "$work/root"
if [ "$mode" = feedbackd ]; then
    if [[ -n ${2:-} ]]; then
        guest=$(realpath -e -- "$2")
        [[ $guest == /tmp/salami-qemu-hall.*/root ]]
        test -r "$guest/etc/salami-phosh-release"
        rmdir "$work/root"
        ln -s "$guest" "$work/root"
    else
        archive=/opt/salami-build/phosh-peripherals-20261205T155157Z/artifacts/rootfs.tar.xz
        tar --xattrs --xattrs-include='*' --acls --numeric-owner -xpf "$archive" -C "$work/root"
    fi
    rule=${src%/build/hardware-peripherals-20261205/hall-trial}/config/70-salami-feedbackd.rules
    install -m 644 "$rule" "$work/root/usr/lib/udev/rules.d/70-salami-feedbackd.rules"
    mkdir -p "$work/root/fixture" "$work/root/etc/systemd/system"
    install -m 755 "$src/feedbackd-guest.sh" "$src/feedbackd-profiles.sh" "$work/root/fixture/"
    cat > "$work/root/etc/systemd/system/salami-qemu-feedbackd.service" <<'EOF'
[Unit]
Description=Validate the Salami slider against Ubuntu feedbackd
Requires=systemd-udevd.service dbus.service
After=systemd-udevd.service dbus.service

[Service]
Type=oneshot
ExecStart=/fixture/feedbackd-guest.sh
StandardOutput=journal+console
StandardError=journal+console
EOF
    cat > "$work/root/etc/systemd/system/salami-qemu-feedbackd.target" <<'EOF'
[Unit]
Description=Salami QEMU feedbackd verification
Requires=salami-qemu-feedbackd.service
After=salami-qemu-feedbackd.service
EOF
    ln -sfn salami-qemu-feedbackd.target "$work/root/etc/systemd/system/default.target"
    ln -sfn /dev/null "$work/root/etc/systemd/system/systemd-udev-trigger.service"
else
    mkdir -p "$work/root"/{bin,dev,etc,fixture,proc,run,sbin,sys}
    install -m 755 "$base/initramfs/busybox" "$work/root/bin/busybox"
    for tool in cat grep insmod rmmod poweroff sleep dmesg; do
        ln -s busybox "$work/root/bin/$tool"
    done
    install -m 755 "$src/qemu-init.sh" "$work/root/sbin/init"
    printf 'Salami hall QEMU fixture\n' > "$work/root/etc/salami-phosh-release"
fi
install -m 755 "$work/verify-input" "$work/root/fixture/verify-input"
install -m 755 "$work/read-chip-id" "$work/root/fixture/read-chip-id"
install -m 644 "$work/salami_hall_fixture.ko" "$work/root/fixture/"
if [ "$mode" = mxm1120 ]; then
    install -m 644 "$src/mxm1120/mxm1120-slider.ko" "$work/root/fixture/"
    touch "$work/root/fixture/mxm1120-mode"
elif [ "$mode" = identify ]; then
    install -m 644 "$src/identify/salami-hall-identify.ko" "$work/root/fixture/"
    install -m 755 "$src/qemu-identify.sh" "$work/root/sbin/init"
else
    install -m 644 "$ist8801" "$work/root/fixture/ist8801-hall.ko"
fi
disk="$work/usb.img"
truncate -s "$disk_size" "$disk"
sfdisk --quiet --no-reread --no-tell-kernel "$disk" <<EOF
label: gpt
unit: sectors

start=2048, size=$sectors, type=linux, name="salami_phosh_usb"
EOF
mke2fs -q -t ext4 -F -b 4096 -d "$work/root" -E offset=1048576 "$disk" "$blocks"
log="$src/qemu-hall.log"
if [ "$mode" = feedbackd ]; then log="$src/qemu-feedbackd.log"; fi
if [ "$mode" = mxm1120 ]; then log="$src/mxm1120/qemu-mxm1120.log"; fi
if [ "$mode" = identify ]; then log="$src/identify/qemu-hall-identify.log"; fi
log=${SALAMI_HALL_QEMU_LOG:-$log}
timeout --kill-after=3s "${limit}s" qemu-system-aarch64 -machine virt -cpu cortex-a72 -m "$memory" -smp "$cpus" \
    -kernel "$out/arch/arm64/boot/Image" -dtb "$work/test.dtb" \
    -device qemu-xhci,id=xhci -drive if=none,id=rootusb,format=raw,file="$disk" \
    -device usb-storage,bus=xhci.0,drive=rootusb -nographic -serial stdio -monitor none -nic none -no-reboot \
    > "$log" 2>&1
tr -d '\r' < "$log" > "$work/serial.log"
if [ "$mode" = feedbackd ]; then
    grep -E 'FEEDBACKD_TYPE|TAGS=.*uaccess|Feedbackd slider position|SALAMI_FEEDBACKD_SLIDER_QEMU' "$work/serial.log"
    grep -qF SALAMI_FEEDBACKD_SLIDER_QEMU_PASS "$work/serial.log"
elif [ "$mode" = identify ]; then
    grep -E 'Identified Hall pair|Cannot reserve Hall address|Expected exactly one complete Hall pair|Hall rails|SALAMI_HALL_IDENTIFY_QEMU' "$work/serial.log"
    grep -qxF SALAMI_HALL_IDENTIFY_QEMU_PASS "$work/serial.log"
else
    grep -E 'Identified Hall pair|ABS_SND_PROFILE|open reader|single responding|MXM1120 |SALAMI_HALL_QEMU' "$work/serial.log"
    grep -qxF SALAMI_HALL_QEMU_PASS "$work/serial.log"
fi
