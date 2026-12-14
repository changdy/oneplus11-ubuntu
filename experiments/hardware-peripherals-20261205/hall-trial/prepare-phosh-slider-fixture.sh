#!/bin/bash
set -euo pipefail
here=$(cd -- "$(dirname -- "$0")" && pwd)
base=$1
scratch=$2
root=$3
kind=$4

mkdir "$scratch/hall-modules" "$scratch/hall-identify"
bash "$here/stage-hall-slider-modules.sh" "$base/kernel" "$base/kernel-build" "$here/../../.." \
    "$scratch/hall-modules" "$scratch"
cp "$here/../../../scripts/probes/salami-hall-identify.c" "$scratch/hall-identify/"
printf 'obj-m := salami-hall-identify.o\n' > "$scratch/hall-identify/Makefile"
make -s -C "$base/kernel" O="$base/kernel-build" M="$scratch/hall-identify" \
    ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- modules
modules=("$scratch/slider-fixture/salami_hall_fixture.ko" "$scratch/hall-identify/salami-hall-identify.ko"
         "$scratch/hall-modules/ist8801-hall.ko" "$scratch/hall-modules/mxm1120-slider.ko")
install -m 644 "${modules[@]}" "$root/fixture/"
install -m 755 "$here/setup-slider-ui.sh" "$root/fixture/"
install -m 644 "$here/verify-slider-ui.py" "$root/fixture/"
install -m 644 "$root/fixture/verify-phosh-haptic.py" "$root/fixture/verify_phosh_haptic.py"
printf '%s\n' "$kind" > "$root/fixture/slider-kind"
cat > "$root/etc/systemd/user/salami-slider-ui.target" <<'UNIT'
[Unit]
Description=Phosh graphical session for the isolated Hall fixture
BindsTo=graphical-session.target
After=graphical-session-pre.target
UNIT

qemu-system-aarch64 -machine "virt,dumpdtb=$scratch/qemu.dtb" -cpu cortex-a72 -m 1536 -smp 4 -nographic -nic none
dtc=$base/kernel-build/scripts/dtc/dtc
"$dtc" -q -I dtb -O dts -o "$scratch/qemu.dts" "$scratch/qemu.dtb"
python3 - "$scratch/qemu.dts" "$here/fixture.dtsi" "$here/fixture-slider.dtsi" <<'PY'
from pathlib import Path
import sys

base, *parts = map(Path, sys.argv[1:])
before, after = base.read_text().rsplit('};', 1)
assert not after.strip()
base.write_text(before + ''.join(part.read_text() for part in parts) + '};\n')
PY
"$dtc" -q -I dts -O dtb -o "$scratch/slider-ui.dtb" "$scratch/qemu.dts"
