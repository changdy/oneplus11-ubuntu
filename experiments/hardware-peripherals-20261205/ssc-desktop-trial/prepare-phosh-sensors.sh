#!/bin/bash
set -euo pipefail

base=$1
scratch=$2
root=$3
desktop_packages=${4:-}
here=$(cd -- "$(dirname -- "$0")" && pwd)
repo=${here%/build/hardware-peripherals-20261205/ssc-desktop-trial}
proxy=/tmp/salami-sensor-proxy.DmYaz4t1/iio-sensor-proxy_3.9-1_arm64.deb
read -r ssc < "$here/../ssccli-stage-path.txt"
read -r simulator < "$here/debs-path.txt"
[[ $ssc == /tmp/salami-ssccli.* && $simulator == /tmp/salami-ssc-desktop-debs.* ]]

(cd "$simulator" && sha256sum -c SHA256SUMS)
if [[ -n $desktop_packages ]]; then
    (cd "$desktop_packages" && sha256sum -c SHA256SUMS)
    for package in "$desktop_packages/"*.deb; do
        dpkg-deb -x "$package" "$root"
    done
else
    printf 'a72d111ca58c22dd7f2b71ed20001425fc180a5581df8c07c0420aaaeba61415  %s\n' "$proxy" | sha256sum -c -
    (cd "$here/startup-candidate" && sha256sum -c SHA256SUMS)
    dpkg-deb -x "$proxy" "$root"
    install -m 755 "$here/startup-candidate/iio-sensor-proxy" "$root/usr/libexec/"
    cp -a "$ssc/stage/usr/lib/aarch64-linux-gnu/"libssc.so.2* "$root/usr/lib/aarch64-linux-gnu/"
    install -m 644 "$repo/config/81-salami-ssc-accelerometer.rules" "$root/usr/lib/udev/rules.d/"
fi
for package in "$simulator/"*.deb; do
    dpkg-deb -x "$package" "$root"
done
sed -i "/^        print('SSC DATA', data)$/d" "$root/usr/lib/python3/dist-packages/ssc_server/ssc.py"

module=$scratch/ssc-module
mkdir "$module"
cp "$here"/fixture-{fastrpc,backlight}.c "$module/"
printf 'obj-m := fixture-fastrpc.o fixture-backlight.o\n' > "$module/Makefile"
make -s -C "$base/kernel" O="$base/kernel-build" M="$module" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- LOCALVERSION= modules
install -m 644 "$module"/*.ko "$root/fixture/"
install -m 755 "$here/setup-sensors-ui.sh" "$root/fixture/"
install -m 644 "$here/verify-phosh-sensors.py" "$root/fixture/"

cat > "$root/etc/systemd/system/salami-ssc-mock.service" <<'UNIT'
[Service]
Environment=PROTOCOL_BUFFERS_PYTHON_IMPLEMENTATION=python
Environment=PYTHONPATH=/usr/lib/python3/dist-packages/ssc_server
Environment=PYTHONUNBUFFERED=1
ExecStart=/usr/bin/python3 /usr/libexec/installed-tests/libssc/ssc-server
UNIT
