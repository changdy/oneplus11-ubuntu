set -euo pipefail
if [ "${1:-}" != --in-private-mounts ]; then
    exec unshare --mount --propagation private bash "$0" --in-private-mounts "$@"
fi
shift
mode=${1:-normal}
case "$mode" in normal|early-stock|early-candidate|candidate-empty|candidate-activated|pulse|pulse-fault) ;; *) exit 2;; esac

here=$(cd -- "$(dirname -- "$0")" && pwd)
repo=${here%/build/hardware-peripherals-20261205/ssc-desktop-trial}
base=/opt/salami-build/phosh-adsp-numeric-ssh-20261204T145126Z/work
ubuntu=/opt/salami-build/phosh-peripherals-20261205T155157Z/work/rootfs
proxy=/tmp/salami-sensor-proxy.DmYaz4t1
read -r ssc < "$here/../ssccli-stage-path.txt"
read -r debs < "$here/debs-path.txt"
[[ $ssc == /tmp/salami-ssccli.* && $debs == /tmp/salami-ssc-desktop-debs.* ]]
scratch=$(mktemp -d /tmp/salami-ssc-desktop.XXXXXXXX)
cleanup() {
    if mountpoint -q "$scratch"; then umount "$scratch"; fi
    rmdir "$scratch"
}
trap cleanup EXIT
mount -t tmpfs -o mode=0700,size=640M tmpfs "$scratch"
root=$scratch/root
mkdir -p "$scratch/module" "$root"/{bin,dev,etc,lib,proc,run,sbin,sys,usr,fixture}
mkdir -p "$root"/{etc/udev/rules.d,usr/lib/udev/rules.d,usr/libexec}
mkdir "$root/fixture/services"

printf 'a72d111ca58c22dd7f2b71ed20001425fc180a5581df8c07c0420aaaeba61415  %s\n' \
    "$proxy/iio-sensor-proxy_3.9-1_arm64.deb" | sha256sum -c -
(cd "$debs" && sha256sum -c SHA256SUMS)
if [[ $mode == *candidate* ]]; then
    (cd "$here/startup-candidate" && sha256sum -c SHA256SUMS)
    binary=$here/startup-candidate/iio-sensor-proxy
else
    binary=$proxy/stage/usr/libexec/iio-sensor-proxy
fi
install -m 755 "$binary" "$root/usr/libexec/"
if [ "$mode" != candidate-empty ]; then
    install -m 644 "$proxy/stage/usr/lib/udev/rules.d/80-iio-sensor-proxy.rules" "$root/usr/lib/udev/rules.d/"
fi
cp -a "$debs/stage/usr/." "$root/usr/"
# The server reads this data on every sample; suppress the package's dump of the entire fixture.
sed -i "/^        print('SSC DATA', data)$/d" "$root/usr/lib/python3/dist-packages/ssc_server/ssc.py"
if [[ $mode == early-* || $mode == candidate-activated ]]; then
    python3 "$here/delay-first-discovery.py" "$root/usr/libexec/installed-tests/libssc/ssc-server"
fi
if [ "$mode" = candidate-activated ]; then
    cat > "$root/fixture/services/net.hadess.SensorProxy.service" <<'SERVICE'
[D-BUS Service]
Name=net.hadess.SensorProxy
Exec=/usr/libexec/iio-sensor-proxy --verbose
User=root
SERVICE
fi
if [[ $mode == pulse* ]]; then
    install -D -m 755 "$ssc/stage/usr/bin/ssccli" "$root/usr/bin/ssccli"
    sed 's:/sys/class/leds/white\:flash/brightness:/run/ssc-fixture-brightness:g' \
        "$repo/scripts/initramfs/ssc-sampling.sh" > "$root/fixture/ssc-sampling.sh"
    install -m 644 "$here/fixture-pulse.sh" "$root/fixture/"
fi
python3 "$here/stage-arm-runtime.py" "$ubuntu" "$root" "$ssc/stage"

cp "$here/fixture-fastrpc.c" "$scratch/module/"
printf 'obj-m := fixture-fastrpc.o\n' > "$scratch/module/Makefile"
make -s -C "$base/kernel" O="$base/kernel-build" M="$scratch/module" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- modules
install -m 644 "$scratch/module/fixture-fastrpc.ko" "$root/fixture/"
install -m 755 "$base/initramfs/busybox" "$root/bin/busybox"
for applet in sh insmod sleep poweroff mkdir; do ln -s busybox "$root/bin/$applet"; done
if [[ $mode == pulse* ]]; then
    for applet in awk cat grep head wc; do ln -s busybox "$root/bin/$applet"; done
fi
install -m 755 "$here/qemu-init.sh" "$root/sbin/init"
install -m 644 "$here"/{dbus.conf,verify-ssc.py,fixture-polkit.py} "$root/fixture/"
install -m 644 "$repo/config/81-salami-ssc-accelerometer.rules" "$root/fixture/"
printf '%s\n' "$mode" > "$root/fixture/test-mode"
printf 'Salami SSC QEMU fixture\n' > "$root/etc/salami-phosh-release"
printf '71533f7a98544632a3d6c695bc227dab\n' > "$root/etc/machine-id"
printf 'root:x:0:0:root:/root:/bin/sh\n' > "$root/etc/passwd"
printf 'root:x:0:\n' > "$root/etc/group"

media=$scratch/usb.img
truncate -s 256M "$media"
sfdisk --quiet --no-reread --no-tell-kernel "$media" <<'GPT'
label: gpt
unit: sectors

start=2048, size=520192, type=linux, name="salami_phosh_usb"
GPT
mke2fs -q -t ext4 -F -b 4096 -d "$root" -E offset=1048576 "$media" 65024
log=$here/qemu-ssc-dbus.log
if [ "$mode" != normal ]; then log=$here/qemu-ssc-$mode.log; fi
limit=190s
if [[ $mode == pulse* ]]; then limit=300s; fi
timeout --kill-after=3s "$limit" qemu-system-aarch64 -machine virt -cpu cortex-a72 -m 1024 -smp 2 \
    -kernel "$base/kernel-build/arch/arm64/boot/Image" \
    -device qemu-xhci,id=xhci -drive if=none,id=rootusb,format=raw,file="$media" \
    -device usb-storage,bus=xhci.0,drive=rootusb -nographic -serial stdio -monitor none -nic none -no-reboot \
    > "$log" 2>&1
grep -aE 'SSC baseline|SSC initial state|SSC D-Bus sample|SALAMI_SSC_DESKTOP|SALAMI_SSC_EARLY|SALAMI_SSC_PULSE' "$log"
if [ "$mode" = early-stock ]; then
    grep -aFq SALAMI_SSC_EARLY_STOCK_REPRODUCED "$log"
elif [ "$mode" = candidate-empty ]; then
    grep -aFq SALAMI_SSC_DESKTOP_EMPTY_PASS "$log"
elif [ "$mode" = pulse ]; then
    grep -aFq SALAMI_SSC_PULSE_QEMU_PASS "$log"
elif [ "$mode" = pulse-fault ]; then
    grep -aFq SALAMI_SSC_PULSE_FAULT_QEMU_PASS "$log"
else
    grep -aFq SALAMI_SSC_DESKTOP_QEMU_PASS "$log"
fi
grep -aFq SALAMI_SSC_DESKTOP_FIXTURE_EXIT=0 "$log"
if [ "$mode" = candidate-activated ]; then
    grep -aFq SALAMI_SSC_DESKTOP_ACTIVATION_PASS "$log"
fi
