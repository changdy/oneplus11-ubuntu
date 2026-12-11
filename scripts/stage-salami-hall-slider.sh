#!/bin/sh
set -eu

if [ "$#" -ne 3 ]; then
    printf 'Usage: %s ROOTFS KERNEL_RELEASE HALL_MODULE_DIRECTORY\n' "$0" >&2
    exit 2
fi

repo=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
root=$(realpath -e -- "$1")
release=$2
modules_dir=$3
test -d "$root"
test "$root" != /
test -n "$release"

set -- "$modules_dir/salami-hall-identify.ko" \
    "$modules_dir/ist8801-hall.ko" "$modules_dir/mxm1120-slider.ko"
for module do
    vermagic=$(modinfo -F vermagic "$module")
    if [ "${vermagic%% *}" != "$release" ]; then
        printf '%s is for %s, expected %s\n' "$module" "${vermagic%% *}" "$release" >&2
        exit 1
    fi
done

target=$root/usr/lib/salami/hall-slider
install -d -m 755 "$target"
install -m 644 "$@" "$target/"
install -m 644 "$repo/scripts/initramfs/hall-slider-probe.sh" "$target/"
install -m 755 "$repo/scripts/salami-hall-slider-service.sh" "$target/service.sh"
printf '%s\n' "$release" > "$target/kernel-release"
install -D -m 644 "$repo/config/70-salami-feedbackd.rules" \
    "$root/usr/lib/udev/rules.d/70-salami-feedbackd.rules"
install -D -m 644 "$repo/config/salami-hall-slider.service" \
    "$root/usr/lib/systemd/system/salami-hall-slider.service"
systemctl --root "$root" enable salami-hall-slider.service
