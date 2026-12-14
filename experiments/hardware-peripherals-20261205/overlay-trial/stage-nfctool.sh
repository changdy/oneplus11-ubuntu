set -euo pipefail
root=$1
work=$2
ubuntu=/opt/salami-build/phosh-peripherals-20261205T155157Z/work/rootfs
package=/tmp/salami-nfc-tools.sEASGEKG/neard-tools_0.20-3_arm64.deb
printf '%s  %s\n' cf74b9b918376679cc41747b92cc3a9a0b0cc39189b867fa338e2b1e98e1c43c "$package" | sha256sum -c -
dpkg-deb -x "$package" "$work/nfctool"
nfctool=$(find "$work/nfctool" -type f -name nfctool -print -quit)
install -D -m 755 "$nfctool" "$root/nci/nfctool"
install -m 755 "$ubuntu/lib/ld-linux-aarch64.so.1" "$root/nci/ld.so"
mkdir -p "$root/nci/lib"
qemu-aarch64-static -L "$ubuntu" -E LD_TRACE_LOADED_OBJECTS=1 "$nfctool" > "$work/nfctool-libs.txt"
if grep -Fq 'not found' "$work/nfctool-libs.txt"; then
    cat "$work/nfctool-libs.txt"
    exit 1
fi
while read -r library path; do
    install -m 644 "$ubuntu$path" "$root/nci/lib/$library"
done < <(awk '$2 == "=>" && $3 ~ /^\// { print $1, $3 }' "$work/nfctool-libs.txt")
