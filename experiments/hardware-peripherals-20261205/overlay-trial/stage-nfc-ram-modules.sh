set -euo pipefail
kernel=$1
out=$2
repo=$3
target=$4
scratch=$5
make_args=(-s -C "$kernel" O="$out" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- LOCALVERSION=)
mkdir -p "$target" "$scratch/driver"
if [ ! -s "$out/Module.symvers" ]; then
    install -m 644 "$out/vmlinux.symvers" "$out/Module.symvers"
fi
if [ ! -s "$out/scripts/module.lds" ]; then
    make "${make_args[@]}" modules_prepare
fi

closure=(net/rfkill/rfkill.ko net/nfc/nfc.ko net/nfc/nci/nci.ko)
mkdir "$scratch/nci-source"
cp "$kernel/net/nfc/nci/core.c" "$scratch/nci-source/"
patch --batch --forward --fuzz=0 -d "$scratch/nci-source" -p4 < "$repo/patches/salami-sn110-cmd-error.patch"
unshare --mount --propagation private bash -ec '
    mount --bind "$1" "$2"
    shift 2
    exec make "$@"
' _ "$scratch/nci-source/core.c" "$kernel/net/nfc/nci/core.c" "${make_args[@]}" -j4 "${closure[@]}"
install -m 644 "${closure[@]/#/$out/}" "$target/"

cp "$kernel"/drivers/nfc/nxp-nci/{core.c,firmware.c,i2c.c,nxp-nci.h,Makefile} "$scratch/driver/"
patch --batch --forward --fuzz=0 -d "$scratch/driver" -p4 < "$repo/patches/salami-sn110-transport.patch"
make "${make_args[@]}" M="$scratch/driver" modules
install -m 644 "$scratch/driver"/nxp-nci{,_i2c}.ko "$target/"

release=$(cat "$out/include/config/kernel.release")
for module in "$target"/*.ko; do
    aarch64-linux-gnu-strip --strip-debug "$module"
    test "$(modinfo -F vermagic "$module" | cut -d' ' -f1)" = "$release"
    printf '%s depends on [%s]\n' "${module##*/}" "$(modinfo -F depends "$module")"
    tr ',' '\n' <<< "$(modinfo -F depends "$module")" | while IFS= read -r dependency; do
        test -z "$dependency" || test -s "$target/$dependency.ko" || test -s "$target/${dependency//_/-}.ko"
    done
done
