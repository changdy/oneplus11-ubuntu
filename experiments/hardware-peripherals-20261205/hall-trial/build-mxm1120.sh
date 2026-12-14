set -euo pipefail
trial=$(cd -- "$(dirname -- "$0")" && pwd)
base=/opt/salami-build/phosh-adsp-numeric-ssh-20261204T145126Z/work
work=$(mktemp -d /tmp/salami-mxm1120-build.XXXXXXXX)
target=$trial/mxm1120
mkdir -p "$target"
bash "$trial/recover-mxm1120-source.sh"
cp "$trial/negroni-mxm1120-slider.c" "$work/mxm1120-slider.c"
printf 'obj-m := mxm1120-slider.o\n' > "$work/Makefile"
make -s -C "$base/kernel" O="$base/kernel-build" M="$work" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- modules
install -m 644 "$work/mxm1120-slider.ko" "$target/"
git -C "$base/kernel" rev-parse HEAD > "$target/KERNEL-SOURCE-REVISION"
modinfo -F vermagic "$target/mxm1120-slider.ko" > "$target/KERNEL-VERMAGIC"
modinfo -F alias "$target/mxm1120-slider.ko"
(cd "$target" && sha256sum KERNEL-SOURCE-REVISION KERNEL-VERMAGIC mxm1120-slider.ko > SHA256SUMS && sha256sum -c SHA256SUMS)
