#!/usr/bin/env bash
# Produce local PHB110 artifacts only. No device I/O or installation.
set -euo pipefail
umask 077
if [[ $EUID != 0 || ( $# != 4 && ! ( $# == 5 && $5 == --f11-ncm ) ) ]]; then
    echo "Usage (Linux root): $0 BASE F11_USB_OUTPUT MM_RECONNECT_OUTPUT NEW_OUTPUT [--f11-ncm]" >&2
    exit 2
fi
repo=$(cd -- "$(dirname -- "$0")/.." && pwd)
base=$(realpath -e -- "$1")
boot=$(realpath -e -- "$2")
mm=$(realpath -e -- "$3")
out=$(realpath -m -- "$4")
deb=modemmanager_1.25.95-1ubuntu1+salami1_arm64.deb

# A bare F boot, the standalone USB trial and SMS trials are incompatible.
(cd "$boot"; sha256sum --strict --quiet -c SHA256SUMS)
(cd "$mm"; sha256sum --strict --quiet -c SHA256SUMS)
mkdir -m 0700 -- "$out"
cd "$out"
mkdir artifacts
variant=--f11-usb
if [[ $# == 5 ]]; then
    variant=$5
    (cd "$boot"; sha256sum --strict -c "$repo/config/phb110-f11-ncm.sha256")
fi
install -m 0600 "$boot/lab-F/boot.img" "$boot/kernel.notes" "$mm/$deb" artifacts/
install -m 0700 "$boot/phb110-mdss-idle.py" artifacts/
if [[ $variant == --f11-ncm ]]; then
    for file in lab-F/boot.img kernel.notes phb110-mdss-idle.py; do
        cmp "$boot/$file" "artifacts/${file##*/}"
    done
else
    (cd artifacts; sha256sum --strict -c - <<'PINS'
f4f42a3ec18c5a41f7bfad634749f4fd45a4bc35b90457eff9a8d89e45893560  boot.img
6e8c5b38cf0d8e0afc3ef6204c067dd0a9fd45e10798720636e9043ce4bcf08c  kernel.notes
05030796e3c5becf13492ddf7f8da47485a61046a0d0f282ee7e2dd7a7784274  phb110-mdss-idle.py
PINS
    )
fi
(cd artifacts; echo "c92b4974dcad462da9f6f020565da70ac608bfb70ed536458f0f4306f5025a39  $deb" | sha256sum --strict -c -)

bash "$repo/scripts/peripherals/build-peripheral-modules.sh" "$base" "$out/modules" --hall-runtime
bash "$repo/scripts/peripherals/package-hall-installed.sh" "$base" "$boot" "$out/modules" "$out/hall" "$variant"
install -m 0600 hall/salami-hall-slider_arm64.deb artifacts/
install -m 0644 "$repo/config/salami-81voltd.conf" artifacts/65-salami.conf
install -m 0644 "$repo/config/80-salami-charge-limit.rules" artifacts/
install -m 0755 "$repo/scripts/check-salami-ims.py" artifacts/check-ims
cd artifacts
sha256sum -- * > ../SHA256SUMS
sha256sum --strict -c ../SHA256SUMS
mv ../SHA256SUMS .
echo "Local candidate (hardware validation pending): $PWD"
