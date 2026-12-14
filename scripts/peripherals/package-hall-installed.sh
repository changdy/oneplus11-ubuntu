#!/usr/bin/env bash
# Package the live overlay for a specific installed kernel. No boot image writes.
set -euo pipefail
if [[ $# != 4 ]]; then
    echo "Usage: $0 PHOSH_BUILD_DIRECTORY INSTALLED_BOOT_ARTIFACTS HALL_RUNTIME_MODULES NEW_OUTPUT" >&2
    exit 2
fi
repo=$(cd -- "$(dirname -- "$0")/../.." && pwd)
obj=$(realpath -e "$1/work/kernel-build")
boot=$(realpath -e "$2")
modules=$(realpath -e "$3")
out=$(realpath -m "$4")
mkdir "$out"
root=$out/package
target=$root/usr/lib/salami/hall-slider
systemd=$root/usr/lib/systemd
release=$(<"$obj/include/config/kernel.release")

(cd "$modules"; sha256sum -c --strict SHA256SUMS)
(cd "$boot"
 for file in Module.symvers kernel.config kernel.notes salami.dtb; do
     grep -F "  $file" SHA256SUMS | sha256sum -c --strict
 done)
cmp "$obj/Module.symvers" "$boot/Module.symvers"
config() { sed -E '/^CONFIG_(CMDLINE|INITRAMFS_SOURCE)=/d' "$1"; }
diff -u <(config "$obj/.config") <(config "$boot/kernel.config")
[[ $(modinfo -F vermagic "$modules/salami_hall_runtime_overlay.ko") == "$release "* ]]
"$obj/scripts/dtc/fdtoverlay" -i "$boot/salami.dtb" -o "$out/merged.dtb" "$modules/salami-hall-live.dtbo"
"$obj/scripts/dtc/dtc" -q -I dtb -O dts "$boot/salami.dtb" -o "$out/base.dts"
"$obj/scripts/dtc/dtc" -q -I dtb -O dts "$out/merged.dtb" -o "$out/merged.dts"
node() { sed -n "/^[[:space:]]*$2 {$/,/^[[:space:]]*};$/p" "$out/$1.dts"; }
node base pinctrl@f100000 | grep -F 'phandle = <0x7b>;'
node base i2c@884000 | grep -F 'status = "disabled";'
node merged i2c@884000 | grep -F 'status = "okay";'
node merged hall-sensor@c | grep -F 'interrupts = <0x11 0x02>;'
node merged hall-sensor@d | grep -F 'interrupts = <0x0e 0x02>;'

mkdir -p "$root"/{DEBIAN,etc/systemd/system}
sh "$repo/scripts/stage-salami-hall-slider.sh" "$root" "$release" "$modules"
# The installer enables the service only after checking the running kernel.
systemctl --root "$root" disable salami-hall-slider.service
install -m 644 "$modules/salami_hall_runtime_overlay.ko" "$target/"
install -m 755 "$modules/read-hall-slider" "$target/"
install -m 755 "$repo/scripts/probe-salami-hall-runtime.sh" "$target/overlay.sh"
install -m 755 "$repo/scripts/salami-slider-osd.py" "$target/osd.py"
ln -s kernel-release "$target/kernel-release.txt"
digest=$(sha256sum "$boot/kernel.notes" | cut -d' ' -f1)
printf '%s  /sys/kernel/notes\n' "$digest" > "$target/kernel.sha256"
(cd "$target"; sha256sum -- *.ko *.sh osd.py read-hall-slider kernel-release > SHA256SUMS)
install -D -m 644 "$repo/config/salami-hall-runtime.conf" \
    "$systemd/system/salami-hall-slider.service.d/installed.conf"
install -D -m 644 "$repo/config/salami-slider-osd.service" "$systemd/user/salami-slider-osd.service"
mkdir -p "$systemd/user/fbd-alert-slider.service.wants"
ln -s ../salami-slider-osd.service "$systemd/user/fbd-alert-slider.service.wants/"
cat > "$root/DEBIAN/control" <<EOF
Package: salami-hall-slider
Version: 1+$(date -u +%Y%m%d%H%M%S)
Architecture: arm64
Maintainer: Salami Ubuntu <salami@localhost>
Depends: bash, kmod, systemd, udev (>= 251), util-linux, feedbackd, python3-gi
Description: OnePlus 11 Hall alert slider and Phosh profile display
 Requires kernel notes SHA-256 $digest.
EOF
dpkg-deb --root-owner-group --build "$root" "$out/salami-hall-slider_arm64.deb"
(cd "$out"; sha256sum salami-hall-slider_arm64.deb > SHA256SUMS)
