#!/usr/bin/env bash
# Build the dedicated RAM installer and the persistent boot image from the tested PHB110 pair.
set -euo pipefail
umask 077
[[ $# == 3 || $# == 4 ]] || { echo 'Usage: build-userdata.sh BASE_BUILD TESTED_ARTIFACTS NEW_OUTPUT [REUSE_USERDATA_ARTIFACTS]' >&2; exit 2; }
project=$(cd -- "$(dirname -- "$0")/.." && pwd)
work=$(realpath -e -- "$1")/work
tested=$(realpath -e -- "$2")
out=$(realpath -m -- "$3")
[[ ! -e $out && $out != *[!a-zA-Z0-9_./+-]* ]]
(cd "$tested" && sha256sum --strict --quiet -c SHA256SUMS)
printf '%s  %s\n' 48f0667db0ee0a006b70f733f959d3ab41b8912984025fb6184a935073abf840 "$tested/boot-ufs-trial.img" \
    760611fa267f52d4a04770fa2a35b7eed4581ea4198b5b1a6129a760d0380eaf "$tested/root-ufs-trial.ext4.zst" | sha256sum --strict --quiet -c -
mkdir -m 700 "$out"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
stage=$out/work
mkdir "$stage"
roles=(userdata install)
if [[ $# == 4 ]]; then
    reuse=$(realpath -e -- "$4")
    (cd "$reuse" && sha256sum --quiet --strict -c SHA256SUMS)
    for item in build-id.txt root.ext4.gz userdata-payload usb-known-hosts boot-userdata.img Image-userdata avb-userdata.txt; do
        cp --reflink=auto "$reuse/$item" "$stage/"
    done
    roles=(install)
else
printf 'phb110-ubuntu-userdata-%s\n' "$(date -u +%Y%m%dT%H%M%SZ)" > "$stage/build-id.txt"
zstd -dq --sparse "$tested/root-ufs-trial.ext4.zst" -o "$tmp/root.ext4"
printf '%s  %s\n' c69b172820add11b8173bc2494c80a90dd8c528cd7c184d08bf0d3bad90ff97d "$tmp/root.ext4" | sha256sum --quiet -c -
cat > "$tmp/udev.rules" <<'EOF'
ACTION!="add", GOTO="salami_ufs_end"
SUBSYSTEM!="block", GOTO="salami_ufs_end"
KERNELS!="1d84000.ufshc", GOTO="salami_ufs_end"
ENV{DEVTYPE}=="disk", KERNELS=="*:0:0:0", GOTO="salami_ufs_end"
ENV{DEVTYPE}=="partition", KERNELS=="*:0:0:0", ATTR{partition}=="14", GOTO="salami_ufs_end"
ATTR{ro}=="0", RUN+="/usr/sbin/blockdev --setro %N"
LABEL="salami_ufs_end"
EOF
for spec in "$stage/build-id.txt:/etc/salami-userdata-build" "$tmp/udev.rules:/etc/udev/rules.d/60-salami-ufs-read-only.rules"; do
    file=${spec%:*}; dest=${spec#*:}
    debugfs -w -R "write $file $dest" "$tmp/root.ext4"
    debugfs -w -R "set_inode_field $dest mode 0100644" "$tmp/root.ext4"
    debugfs -R "cat $dest" "$tmp/root.ext4" 2>/dev/null | cmp "$file" -
done
e2fsck -fn "$tmp/root.ext4"
gzip -1nc "$tmp/root.ext4" > "$stage/root.ext4.gz"
raw=$(sha256sum "$tmp/root.ext4" | cut -d' ' -f1)
[[ $(gzip -dc "$stage/root.ext4.gz" | sha256sum | cut -d' ' -f1) == "$raw" ]]
gz=$(sha256sum "$stage/root.ext4.gz" | cut -d' ' -f1)
bytes=$(stat -c %s "$stage/root.ext4.gz")
(( bytes < 1500*1024*1024 ))
printf '%s %s %s %s\n' "$bytes" "$gz" "$(stat -c %s "$tmp/root.ext4")" "$raw" > "$stage/userdata-payload"
cp "$tested/usb-known-hosts" "$stage/"
fi
aarch64-linux-gnu-gcc -static -Os -s "$project/scripts/initramfs/reboot-fastboot.c" -o "$tmp/salami-fastboot"
python3 "$project/scripts/make-ufs-trial-layout.py" --normalize "$tested/ufs-layout" > "$tmp/ufs-layout"
awk -v id="$stage/build-id.txt" -v layout="$tmp/ufs-layout" -v init="$project/scripts/initramfs/ufs-trial-init.sh" '
    $2=="/init" {$3=init; i++}
    $2=="/etc/build-id" {$3=id; b++}
    $2=="/etc/ufs-layout" {$3=layout; g++}
    $2!="/bin/overlay.ko" {print}
    END {if (i!=1 || b!=1 || g!=1) exit 1}
' "$tested/ramfs.list" > "$tmp/common.list"
printf 'file /bin/salami-fastboot %s 0755 0 0\nfile /bin/userdata-root %s 0400 0 0\n' \
       "$tmp/salami-fastboot" "$project/scripts/initramfs/userdata-root.sh" >> "$tmp/common.list"
cp -a --reflink=auto "$work/kernel-build" "$tmp/obj"
export MKBOOTIMG="$work/mkbootimg/mkbootimg.py" AVBTOOL="$work/avb/avbtool.py" CROSS_COMPILE=aarch64-linux-gnu-
for role in "${roles[@]}"; do
    cp "$tmp/common.list" "$tmp/$role.list"
    if [[ $role == install ]]; then
        printf 'file /bin/install-userdata %s 0400 0 0\nfile /etc/userdata-payload %s 0400 0 0\n' \
               "$project/scripts/initramfs/install-userdata.sh" "$stage/userdata-payload" >> "$tmp/$role.list"
        printf 'file /bin/salami-decompress %s 0755 0 0\n' "$work/rootfs/usr/bin/zstd" >> "$tmp/$role.list"
        probe=$tmp/decoder-test
        mkdir -p "$probe/bin" "$probe/lib"
        cp "$work/rootfs/usr/bin/zstd" "$probe/bin/salami-decompress"
        cp /usr/bin/qemu-aarch64-static "$probe/bin/"
        libs=(ld-linux-aarch64.so.1)
        needed() { aarch64-linux-gnu-readelf -d "$1" | sed -n 's/.*NEEDED.*\[\(.*\)\].*/\1/p'; }
        mapfile -t direct < <(needed "$probe/bin/salami-decompress")
        libs+=("${direct[@]}")
        for ((i=0; i<${#libs[@]}; i++)); do
            lib=${libs[i]}
            [[ ! -e $probe/lib/$lib ]] || continue
            src=$work/rootfs/usr/lib/aarch64-linux-gnu/$lib
            cp -L "$src" "$probe/lib/$lib"
            printf 'file /lib/%s %s 0755 0 0\n' "$lib" "$probe/lib/$lib" >> "$tmp/$role.list"
            mapfile -t deps < <(needed "$src")
            libs+=("${deps[@]}")
        done
        expected=$(awk '{print $4}' "$stage/userdata-payload")
        observed=$(chroot "$probe" /bin/qemu-aarch64-static /lib/ld-linux-aarch64.so.1 --library-path /lib \
            /bin/salami-decompress -dc < "$stage/root.ext4.gz" | sha256sum | cut -d' ' -f1)
        [[ $observed == "$expected" ]]
        echo "Isolated ARM64 installer decoder verified full image $observed" | tee "$stage/decoder-check.txt"
    fi
    "$work/initramfs/gen_init_cpio" -t 0 "$tmp/$role.list" > "$tmp/$role.cpio"
    make -s -C "$work/kernel" O="$tmp/obj" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- LOCALVERSION= \
         CONFIG_INITRAMFS_SOURCE="$tmp/$role.cpio" -j5 Image
    grep -Fq "$tmp/$role.cpio" "$tmp/obj/usr/.initramfs_inc_data.cmd"
    cmp "$work/kernel-build/Module.symvers" "$tmp/obj/Module.symvers"
    cmp "$tested/salami.dtb" "$tmp/obj/arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dtb"
    cp "$tmp/obj/arch/arm64/boot/Image" "$stage/Image-$role"
    cat "$stage/Image-$role" "$tested/salami.dtb" > "$tmp/obj/Image-dtb"
    SALAMI_BOOT_ONLY=1 sh "$work/reference/tools/package-kernel.sh" "$work/kernel" "$tmp/obj" "$tmp/pkg-$role" "$role"
    [[ $(cat "$tmp/pkg-$role/kernel-release.txt") == 7.3.5-salami-phosh-adsp ]]
    cp "$tmp/pkg-$role/boot.img" "$stage/boot-$role.img"
    cp "$tmp/pkg-$role/evidence/avb.txt" "$stage/avb-$role.txt"
    [[ $(stat -c %s "$stage/boot-$role.img") == 201326592 ]]
done
cp "$tested/SOURCES.txt" "$stage/SOURCES.txt"
sha256sum "$project"/scripts/initramfs/{ufs-trial-init.sh,userdata-root.sh,install-userdata.sh,reboot-fastboot.c} \
    "$project/scripts/build-userdata.sh" >> "$stage/SOURCES.txt"
(cd "$stage" && sha256sum -- * > "$out/checks" && mv "$out/checks" SHA256SUMS && sha256sum --strict --quiet -c SHA256SUMS)
mv "$stage" "$out/artifacts"
echo "Built $out/artifacts"
