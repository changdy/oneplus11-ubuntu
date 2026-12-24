#!/usr/bin/env bash
set -euo pipefail
if [[ $EUID != 0 || ($# != 2 && ! ($# == 3 && $3 == --hall-runtime)) ]]; then
    printf 'Usage (as root): %s PHOSH_BUILD_DIRECTORY NEW_MODULE_DIRECTORY [--hall-runtime]\n' "$0" >&2
    exit 2
fi

repo=$(cd -- "$(dirname -- "$0")/../.." && pwd)
base=$(realpath -e -- "$1")/work
output=$(realpath -m -s -- "$2")
[[ ! -e $output && ! -L $output ]] || { echo "Output already exists: $output" >&2; exit 2; }
scratch=$(mktemp -d -- "$(dirname -- "$output")/.salami-modules.XXXXXXXX")
printf 'Build directory: %s\n' "$scratch"
exec unshare --mount --propagation private bash -s -- "$repo" "$base" "$scratch" "$output" "${3:-}" <<'BUILD'
set -euo pipefail
repo=$1 base=$2 scratch=$3 output=$4
for subdir in kernel kernel-build; do
    layers=$scratch/$subdir
    mkdir -p "$layers"/{lower,upper,work}
    mount --bind "$base/$subdir" "$layers/lower"
    mount -o remount,bind,ro "$layers/lower"
    mount -t overlay overlay -o "lowerdir=$layers/lower,upperdir=$layers/upper,workdir=$layers/work" "$base/$subdir"
done

source=$base/kernel
obj=$base/kernel-build
modules=$scratch/modules
mkdir -p "$modules" "$scratch"/{ist8801,mxm1120,identify,nfc/drivers/nfc,nfc/net}
export ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- LOCALVERSION=

(
    cd "$scratch/ist8801"
    git apply --whitespace=nowarn --include=drivers/input/misc/ist8801-hall.c \
        "$repo/references/salami-mainline/patches/0005-input-drivers.patch"
    sed 's/\r$//' drivers/input/misc/ist8801-hall.c > ist8801-hall.c
    patch --batch --fuzz=0 -p1 < "$repo/patches/salami-ist8801-safe-unbind.patch"
    patch --batch --fuzz=0 -p1 < "$repo/patches/salami-ist8801-profile.patch"
    printf '%s\n' 'obj-m := ist8801-hall.o' > Makefile
)
install -m 644 "$repo/scripts/probes/mxm1120-slider.c" "$scratch/mxm1120/"
printf '%s\n' 'obj-m := mxm1120-slider.o' > "$scratch/mxm1120/Makefile"
install -m 644 "$repo/scripts/probes/salami-hall-identify.c" "$scratch/identify/"
printf '%s\n' 'obj-m := salami-hall-identify.o' > "$scratch/identify/Makefile"
if [[ $5 == --hall-runtime ]]; then
    mkdir "$scratch/overlay"
    cp "$repo/scripts/probes/"{salami-hall-runtime-overlay.c,salami-runtime-overlay.h} "$scratch/overlay/"
    "$obj/scripts/dtc/dtc" -q -I dts -O dtb "$repo/config/salami-hall-live-overlay.dts" -o "$modules/salami-hall-live.dtbo"
    install -m 644 "$modules/salami-hall-live.dtbo" "$scratch/overlay/salami-hall-live.dtbo"
    install -m 644 "$repo/drivers/hall/salami-hall-blob.S" "$scratch/overlay/blob.S"
    printf '%s\n' 'obj-m := salami_hall_runtime_overlay.o' 'salami_hall_runtime_overlay-y := salami-hall-runtime-overlay.o blob.o' 'asflags-y := -I$(src)' > "$scratch/overlay/Makefile"
    extra=(overlay)
    files=("$scratch/overlay/salami_hall_runtime_overlay.ko")
else
    cp -a "$source/drivers/nfc/nxp-nci" "$scratch/nfc/drivers/nfc/"
    cp -a "$source/net/nfc" "$scratch/nfc/net/"
    patch --batch --fuzz=0 -d "$scratch/nfc" -p1 < "$repo/patches/salami-sn110-transport.patch"
    patch --batch --fuzz=0 -d "$scratch/nfc" -p1 < "$repo/patches/salami-sn110-cmd-error.patch"
    extra=(nfc/drivers/nfc/nxp-nci nfc/net/nfc/nci)
    files=("$scratch/nfc/net/nfc/nci/nci.ko" "$obj/net/nfc/nfc.ko" "$obj/net/rfkill/rfkill.ko")
fi

for directory in ist8801 mxm1120 identify "${extra[@]}"; do
    make -s -C "$source" O="$obj" M="$scratch/$directory" modules
done
install -m 644 "$scratch/ist8801/ist8801-hall.ko" "$scratch/mxm1120/mxm1120-slider.ko" \
    "$scratch/identify/salami-hall-identify.ko" "${files[@]}" "$modules/"
if [[ $5 != --hall-runtime ]]; then
    install -m 644 "$scratch/nfc/drivers/nfc/nxp-nci/"*.ko "$modules/"
fi
aarch64-linux-gnu-gcc -Wall -Wextra -Werror -O2 -static "$repo/scripts/probes/read-hall-slider.c" -o "$modules/read-hall-slider"
release=$(cat "$obj/include/config/kernel.release")
for module in "$modules/"*.ko; do
    aarch64-linux-gnu-strip --strip-debug "$module"
    vermagic=$(modinfo -F vermagic "$module")
    [[ ${vermagic%% *} == "$release" ]]
done
if [[ $5 == --hall-runtime ]]; then
    (cd "$obj"; sha256sum Module.symvers) > "$modules/abi.sha256"
fi
(cd "$modules"; sha256sum -- * > SHA256SUMS; sha256sum -c --strict SHA256SUMS)
mv -nT -- "$modules" "$output"
[[ ! -e $modules ]] || { echo "Output was created concurrently: $output" >&2; exit 1; }
BUILD
