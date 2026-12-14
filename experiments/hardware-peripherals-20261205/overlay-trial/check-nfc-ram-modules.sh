set -euo pipefail
here=$(cd -- "$(dirname -- "$0")" && pwd)
repo=${here%/build/hardware-peripherals-20261205/overlay-trial}
base=/opt/salami-build/probe-adsp-ssc-smem-20261205T172817Z/work
out=$base/kernel-build
mode=${1:-closure}
scratch=$(mktemp -d /tmp/salami-nfc-module-test.XXXXXXXX)

cleanup() {
    if mountpoint -q "$out"; then umount "$out"; fi
    if mountpoint -q "$scratch/lower"; then umount "$scratch/lower"; fi
    if mountpoint -q "$scratch"; then umount "$scratch"; fi
    rmdir "$scratch"
}
trap cleanup EXIT
mount -t tmpfs -o mode=0700,size=768M tmpfs "$scratch"
mkdir "$scratch"/{lower,upper,overlay-work}
mount --bind "$out" "$scratch/lower"
mount -o remount,bind,ro "$scratch/lower"
mount -t overlay overlay -o "lowerdir=$scratch/lower,upperdir=$scratch/upper,workdir=$scratch/overlay-work" "$out"
case "$mode" in
    closure)
        bash "$here/stage-nfc-ram-modules.sh" "$base/kernel" "$out" "$repo" "$scratch/modules" "$scratch"
        target=$here/nfc-ram-modules
        ;;
    fixture|ndef-fixture)
        mkdir "$scratch/modules"
        if [ ! -s "$out/Module.symvers" ]; then
            install -m 644 "$out/vmlinux.symvers" "$out/Module.symvers"
        fi
        make_args=(-s -C "$base/kernel" O="$out" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- LOCALVERSION=)
        if [ ! -s "$out/scripts/module.lds" ]; then
            make "${make_args[@]}" modules_prepare
        fi
        cp "$here/sn110-test-adapter.c" "$scratch/modules/"
        printf 'obj-m := sn110_test_adapter.o\nsn110_test_adapter-y := sn110-test-adapter.o\n' > "$scratch/modules/Makefile"
        make "${make_args[@]}" M="$scratch/modules" modules
        aarch64-linux-gnu-strip --strip-debug "$scratch/modules/sn110_test_adapter.ko"
        target=$here/nfc-ram-fixture
        if [ "$mode" = ndef-fixture ]; then target=$here/nfc-ndef-fixture; fi
        ;;
    *) exit 2 ;;
esac
mkdir -p "$target"
install -m 644 "$scratch/modules"/*.ko "$target/"
(cd "$target" && sha256sum -- *.ko > SHA256SUMS && sha256sum -c SHA256SUMS)
