set -euo pipefail
kernel=$1
out=$2
repo=$3
modules=$4
scratch=$5
here=$(cd -- "$(dirname -- "$0")" && pwd)
mkdir "$scratch"/{ist8801,mxm1120,slider-fixture}
(
    cd "$scratch/ist8801"
    git apply --whitespace=nowarn --include=drivers/input/misc/ist8801-hall.c \
        "$repo/references/salami-mainline/patches/0005-input-drivers.patch"
    cp drivers/input/misc/ist8801-hall.c .
    patch --batch --fuzz=0 -p1 < "$here/../ist8801-safe-unbind.patch"
    patch --batch --fuzz=0 -p1 < "$repo/patches/salami-ist8801-profile.patch"
)
source=$here/negroni-mxm1120-slider.c
test "$(git hash-object "$source")" = 3e133216241d887bded566e28b07fc4d74c15c04
cp "$source" "$scratch/mxm1120/mxm1120-slider.c"
cp "$here/fixture.c" "$scratch/slider-fixture/"
printf 'obj-m := salami_hall_fixture.o\nsalami_hall_fixture-y := fixture.o\n' > "$scratch/slider-fixture/Makefile"
printf 'obj-m := ist8801-hall.o\n' > "$scratch/ist8801/Makefile"
printf 'obj-m := mxm1120-slider.o\n' > "$scratch/mxm1120/Makefile"
for directory in ist8801 mxm1120 slider-fixture; do
    make -s -C "$kernel" O="$out" M="$scratch/$directory" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- modules
done
for file in "$scratch/ist8801/ist8801-hall.ko" "$scratch/mxm1120/mxm1120-slider.ko" \
    "$scratch/slider-fixture/salami_hall_fixture.ko"; do
    aarch64-linux-gnu-strip --strip-debug "$file"
    test -z "$(modinfo -F depends "$file")"
    modinfo -F vermagic "$file"
done
install -m 644 "$scratch/ist8801/ist8801-hall.ko" "$scratch/mxm1120/mxm1120-slider.ko" "$modules/"
aarch64-linux-gnu-gcc -static -O2 -Wall -Wextra -Werror \
    "$repo/scripts/probes/read-hall-slider.c" -o "$scratch/read-hall-slider"
aarch64-linux-gnu-strip --strip-unneeded "$scratch/read-hall-slider"
