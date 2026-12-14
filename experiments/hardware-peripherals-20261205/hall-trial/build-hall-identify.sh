set -euo pipefail
here=$(cd -- "$(dirname -- "$0")" && pwd)
repo=${here%/build/hardware-peripherals-20261205/hall-trial}
base=/opt/salami-build/phosh-adsp-numeric-ssh-20261204T145126Z/work
kernel=$base/kernel
out=$base/kernel-build
target=$here/identify
work=$(mktemp -d /tmp/salami-identify-build.XXXXXXXX)
test "$(git -C "$kernel" rev-parse HEAD)" = d027b44fc439d27447e9e4c0d442a27416f4dc29
mkdir -p "$target"
cp "$repo/scripts/probes/salami-hall-identify.c" "$work/"
printf 'obj-m := salami-hall-identify.o\n' > "$work/Makefile"
make -s -C "$kernel" O="$out" M="$work" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- modules
install -m 644 "$work/salami-hall-identify.ko" "$target/"

board=$kernel/arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dts
cat "$board" > "$work/board.dts"
printf '\n#include "salami-hall-identify.dtsi"\n' >> "$work/board.dts"
aarch64-linux-gnu-gcc -E -nostdinc -undef -D__DTS__ -x assembler-with-cpp \
    -I "$repo/config" -I "$kernel/scripts/dtc/include-prefixes" -I "$(dirname "$board")" \
    "$work/board.dts" > "$work/board.pre.dts"
"$out/scripts/dtc/dtc" -Wno-unique_unit_address -Wno-avoid_unnecessary_addr_size -I dts -O dtb \
    -o "$target/salami-hall-identify.dtb" "$work/board.pre.dts"
(cd "$repo" && python3 "$here/audit-stock-hall-supplies.py" "$target/salami-hall-identify.dtb") > "$target/dtb-check.log"
tail -n 2 "$target/dtb-check.log"
git -C "$kernel" rev-parse HEAD > "$target/KERNEL-SOURCE-REVISION"
modinfo -F vermagic "$target/salami-hall-identify.ko" > "$target/KERNEL-VERMAGIC"
cd "$target"
sha256sum KERNEL-SOURCE-REVISION KERNEL-VERMAGIC salami-hall-identify.{ko,dtb} > SHA256SUMS
sha256sum -c SHA256SUMS
