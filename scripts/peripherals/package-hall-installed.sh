#!/usr/bin/env bash
# Package the live overlay for a specific installed kernel. No boot image writes.
set -euo pipefail
if [[ $# != 4 && ! ( $# == 5 && ( $5 == --f11-usb || $5 == --f11-ncm ) ) &&
      ! ( $# == 6 && $5 == --mobile ) ]]; then
    echo "Usage: $0 PHOSH_BUILD_DIRECTORY INSTALLED_BOOT_ARTIFACTS HALL_RUNTIME_MODULES NEW_OUTPUT [--f11-usb | --f11-ncm | --mobile K2]" >&2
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
config() { sed -E '/^CONFIG_(CMDLINE|INITRAMFS_SOURCE)=/d' "$1"; }
if [[ ${5:-} == --mobile ]]; then
    fallback=$(realpath -e "$6")
    (cd "$boot"; sha256sum --strict --quiet -c "$repo/config/phb110-split1-20261216.sha256")
    (cd "$fallback"; sha256sum --strict --quiet -c "$repo/config/phb110-full-20261215.sha256")
    (cd "$obj"; sha256sum Module.symvers) | cmp - "$modules/abi.sha256"
    for dir in "$boot" "$fallback"; do
        awk '$3=="vmlinux"' "$obj/Module.symvers" | cmp - "$dir/vmlinux.symvers"
    done
    boot_config=$boot/guard-trial/kernel.config
    cmp "$boot_config" "$fallback/guard-trial/kernel.config"
elif [[ $# == 5 ]]; then
    # F adds exactly one DPU notification to the otherwise unchanged module ABI.
    # Pin both sides and keep the runtime check specific to this kernel.
    if [[ $5 == --f11-ncm ]]; then
        (cd "$boot"; sha256sum --strict -c "$repo/config/phb110-f11-ncm.sha256")
    else
        (cd "$boot"; sha256sum --strict -c - <<'CHECK'
f4f42a3ec18c5a41f7bfad634749f4fd45a4bc35b90457eff9a8d89e45893560  lab-F/boot.img
642194e76141b0d49d696bd4f4acef56718d575f36fdf14d2edb83bfa4e03349  lab-F/kernel.config
6e8c5b38cf0d8e0afc3ef6204c067dd0a9fd45e10798720636e9043ce4bcf08c  kernel.notes
382bf7cfeb7c993586a2497d061c8b6d6c8eee6a2df3f7646f562ba9ac9f2e35  Module.symvers
150f4551fe3f8f3118772d75a348bcd9d00a5c18d18afddc25448b40973524d7  salami.dtb
CHECK
        )
    fi
    awk -F '\t' '$2 == "salami_mm_frame_done" {
        if ($3 != "vmlinux" || $4 != "EXPORT_SYMBOL_GPL") exit 1
        n++; next
    } { print } END {if (n != 1) exit 1}' "$boot/Module.symvers" | cmp "$obj/Module.symvers" -
    boot_config=$boot/lab-F/kernel.config
else
    (cd "$boot"
     for file in Module.symvers kernel.config kernel.notes salami.dtb; do
         grep -F "  $file" SHA256SUMS | sha256sum -c --strict
     done)
    cmp "$obj/Module.symvers" "$boot/Module.symvers"
    boot_config=$boot/kernel.config
fi
diff -u <(config "$obj/.config") <(config "$boot_config")
[[ $(modinfo -F vermagic "$modules/salami_hall_runtime_overlay.ko") == "$release "* ]]
check_overlay() {
    local boot=$1 out=$2
    "$obj/scripts/dtc/fdtoverlay" -i "$boot/salami.dtb" -o "$out/merged.dtb" "$modules/salami-hall-live.dtbo"
    "$obj/scripts/dtc/dtc" -q -I dtb -O dts "$boot/salami.dtb" -o "$out/base.dts"
    "$obj/scripts/dtc/dtc" -q -I dtb -O dts "$out/merged.dtb" -o "$out/merged.dts"
    node() { sed -n "/^[[:space:]]*$2 {$/,/^[[:space:]]*};$/p" "$out/$1.dts"; }
    node base pinctrl@f100000 | grep -F 'phandle = <0x7b>;'
    node base i2c@884000 | grep -F 'status = "disabled";'
    node merged i2c@884000 | grep -F 'status = "okay";'
    node merged hall-sensor@c | grep -F 'interrupts = <0x11 0x02>;'
    node merged hall-sensor@d | grep -F 'interrupts = <0x0e 0x02>;'
}
check_overlay "$boot" "$out"
if [[ ${5:-} == --mobile ]]; then
    mkdir "$out/fallback"
    check_overlay "$fallback" "$out/fallback"
fi

# Keep the outer output private, but generate installable package directories.
umask 022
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
if [[ ${5:-} == --mobile ]]; then
    python3 -IB "$repo/scripts/peripherals/phb110-mobile-boards.py" "$boot" "$fallback" > "$target/boards"
    install -m 755 "$repo/scripts/peripherals/match-phb110-board.sh" "$target/"
    rm "$target/kernel.sha256"
    sed -i 's|^ExecCondition=.*|ExecCondition=/bin/bash /usr/lib/salami/hall-slider/match-phb110-board.sh|' \
        "$systemd/system/salami-hall-slider.service.d/installed.conf"
    sed -i -e '/^ Requires kernel notes/c\ Supports the two verified PHB110 kernels in the accompanying boards file.' \
        -e '/^Depends:/s/$/, libssc2 (= 0.4.4-2.1), iio-sensor-proxy (= 3.9-1+salami2), bubblewrap, psmisc, qrtr-tools, diffutils/' "$root/DEBIAN/control"
    install -m 644 "$repo/config/salami-ssc-display.service" "$systemd/system/"
    install -Dm644 "$repo/config/90-salami-ssc-display.conf" \
        "$systemd/system/iio-sensor-proxy.service.d/90-salami-ssc-display.conf"
    (cd "$target"; sha256sum boards match-phb110-board.sh >> SHA256SUMS)
    (cd "$root"; find usr -type f -print0 | LC_ALL=C sort -z | xargs -0 md5sum > DEBIAN/md5sums)
fi
dpkg-deb --root-owner-group --build "$root" "$out/salami-hall-slider_arm64.deb"
(cd "$out"; sha256sum salami-hall-slider_arm64.deb > SHA256SUMS)
