#!/usr/bin/env bash
# Rebuild the recorded A-slot image, then package the same image with UFS guards.
set -euo pipefail
umask 077
export LC_ALL=C TZ=Asia/Shanghai

if [[ ${1:-} != --private-mounts ]]; then
    exec unshare --mount --propagation private bash "$0" --private-mounts "$@"
fi
shift
if [[ $EUID != 0 || $# != 1 ]]; then
    echo 'Usage (root in SalamiBuild-Ubuntu): bash pack.sh NEW_OUTPUT' >&2
    exit 2
fi

here=$(cd -- "$(dirname -- "$0")" && pwd)
repo=$(realpath "$here/../..")
out=$(realpath -m -- "$1")
work=/opt/salami-build/phosh-hardened-mdss-icc-modclk-20261210/work
src=$work/kernel
obj=$work/kernel-build
reference=$repo/build/antigravity-monitor-20261210/persistent-boot
archive=$repo/build/phb110-recovery-20261211
clock_patch=$repo/patches/salami-ufs-boot-guard.patch
runtime_patch=$repo/patches/salami-ufs-runtime-guard.patch
extract_cpio=$repo/build/rpmh-ufs-runtime-guard-20261211/extract-initramfs.py
pack=$work/reference/tools/package-kernel.sh
release=7.3.5-salami-phosh-adsp-rpmh-trial
dtb_rel=arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dtb
image_rel=arch/arm64/boot/Image
build_id=phb110-ubuntu-userdata-20261205T050700Z
extra_patches=("$repo/build/rpmh-boot-pack-20261212/mm-ram-b.patch" "$repo/build/rpmh-boot-pack-20261212/guard-bcm-a-preflight.patch" "$repo/build/rpmh-boot-pack-20261212/guard-observe-a-observe.patch" "$repo/build/regression-20261212/probe-fix/fix.patch" "$repo/build/mm-display-boot-fix-20261212/retry/private/fix.patch" "$repo/build/mm-boot-continuity-20261212/salami-mm-boot-continuity.patch")

mkdir -m 0700 -- "$out"
scratch=$(mktemp -d /opt/salami-build/ufs-installed-pack.XXXXXXXX)
printf 'Build scratch: %s\n' "$scratch"
# Namespace teardown releases all mounts, including on failure.
mkdir "$scratch/"{src-lower,src-upper,src-work,obj-lower,obj-upper,obj-work,tmp}
export MKBOOTIMG=$work/mkbootimg/mkbootimg.py AVBTOOL=$work/avb/avbtool.py
export CROSS_COMPILE=aarch64-linux-gnu-
export KBUILD_BUILD_TIMESTAMP='Thu Dec 10 14:33:41 CST 2026'
export KBUILD_BUILD_VERSION=4 KBUILD_BUILD_USER=root KBUILD_BUILD_HOST=DESKTOP-TODEFA1

(cd "$reference"; sha256sum --strict -c SHA256SUMS)
(cd "$work/kernel-package"; sha256sum --strict -c SHA256SUMS)
cmp "$reference/linux-image-$release.deb" "$work/kernel-package/linux-image-$release.deb"
cmp "$archive/boot-userdata.img" "$reference/boot-userdata.img"
[[ $(sha256sum < "$archive/boot-userdata.img") == '258aa4ad2c94a1ada036c9422b91acc6243639c0ccc3e90c02246b15ef62a18b  -' ]]
[[ $(git -C "$src" rev-parse HEAD) == 6a08d76244eb41e16e2a93fadf172b69879a3f67 ]]
diff -u <(sed '/^CONFIG_INITRAMFS_SOURCE=/d' "$obj/.config") \
    <(sed '/^CONFIG_INITRAMFS_SOURCE=/d' "$reference/kernel.config")
git -C "$src" rev-parse HEAD > "$out/kernel-base.commit"
git -C "$src" diff --binary HEAD > "$out/installed-source.patch"
sha256sum "$reference/kernel.config" "$reference/linux-image-$release.deb" \
    "$obj/.config" "$obj/Module.symvers" "$obj/$dtb_rel" "$obj/$image_rel" \
    "$obj/arch/arm64/boot/.Image.cmd" "$archive/boot-userdata.img" \
    "$pack" "$MKBOOTIMG" "$AVBTOOL" "$work/mkbootimg/unpack_bootimg.py" \
    "$clock_patch" "$runtime_patch" "$extract_cpio" "$0" > "$out/inputs.sha256"
{
    "${CROSS_COMPILE}gcc" --version
    "${CROSS_COMPILE}ld" --version
    git -C "$work/mkbootimg" rev-parse HEAD
    git -C "$work/avb" rev-parse HEAD
    dpkg-deb -f "$reference/linux-image-$release.deb" Package Version Architecture
} > "$out/toolchain.txt"

cat > "$out/extra.sha256" <<'SHA'
0261b63fba943ab52688cf0d0cbf76a28683aa0a014cbddf7540459719f10d0b  build/rpmh-boot-pack-20261212/mm-ram-b.patch
b4b434331ade7ca267ea127c88e4e753eaf4a4c2138602cc10f0355e309f07ff  build/rpmh-boot-pack-20261212/guard-bcm-a-preflight.patch
c94e289f39d0e12824722587afe48eeb74f6f19626465e8954de7dd7a5b6a0c6  build/rpmh-boot-pack-20261212/guard-observe-a-observe.patch
2e2549487d6f9c79e983aaed15a21bda937d283e1d06d70b4c0a411730b845b3  build/regression-20261212/probe-fix/fix.patch
5f8cdd663a4659b596c2397663d91c791e15dc660f9191174e60a9a03214c828  build/mm-display-boot-fix-20261212/retry/private/fix.patch
3b76e38ab4496e856c927fdd32977b9d298bc3293b3c6795527b77017e22b45d  build/mm-boot-continuity-20261212/salami-mm-boot-continuity.patch
SHA
(cd "$repo" && sha256sum --strict -c "$out/extra.sha256")
sha256sum "${extra_patches[@]}" >> "$out/inputs.sha256"
unpack() {
    python3 "$work/mkbootimg/unpack_bootimg.py" --boot_img "$1" --out "$2"
    [[ ! -s $2/ramdisk ]]
}
unpack "$reference/boot-userdata.img" "$scratch/installed" > "$out/installed-header.txt"
# avbtool resolves the hash descriptor's partition name (boot) next to the image.
ln -s "$reference/boot-userdata.img" "$scratch/installed/boot.img"
python3 "$AVBTOOL" verify_image --image "$scratch/installed/boot.img" > "$out/installed-avb-verify.txt"
python3 "$AVBTOOL" info_image --image "$reference/boot-userdata.img" > "$out/installed-avb-info.txt"
dtb_size=$(stat -c %s "$obj/$dtb_rel")
tail -c "$dtb_size" "$scratch/installed/kernel" | cmp - "$obj/$dtb_rel"
head -c "-$dtb_size" "$scratch/installed/kernel" > "$scratch/installed/Image"
"$src/scripts/extract-ikconfig" "$scratch/installed/Image" | cmp - "$reference/kernel.config"
python3 "$extract_cpio" "$scratch/installed/Image" "$scratch/userdata.cpio"
mkdir "$scratch/cpio-files"
(
    cd "$scratch/cpio-files"
    cpio -id --quiet --no-absolute-filenames 'init' 'etc/build-id' 'etc/ufs-layout' \
        'bin/busybox' 'bin/userdata-root' 'bin/phy-qcom-qmp-ufs.ko' < "$scratch/userdata.cpio"
)
cpio -it --quiet < "$scratch/userdata.cpio" > "$out/initramfs-files.txt"
! grep -Eq '/(install-userdata|salami-trial-reset\.ko|overlay\.ko)$|voice|ims-overlay' "$out/initramfs-files.txt"
cmp "$scratch/cpio-files/init" "$repo/scripts/initramfs/ufs-trial-init.sh"
cmp "$scratch/cpio-files/bin/userdata-root" "$repo/scripts/initramfs/userdata-root.sh"
cmp "$scratch/cpio-files/etc/ufs-layout" /opt/salami-build/ufs-ro-trial-20261205c/artifacts/ufs-layout
[[ $(<"$scratch/cpio-files/etc/build-id") == "$build_id" ]]
cp "$scratch/cpio-files/etc/"{build-id,ufs-layout} "$out/"

# Keep absolute Kbuild paths and the #4 config's original initramfs path.
# The namespace gives make only writable overlays and a private /tmp.
for kind in src obj; do
    mount --bind "${!kind}" "$scratch/$kind-lower"
    mount -o remount,bind,ro "$scratch/$kind-lower"
    mount -t overlay overlay \
        -o "lowerdir=$scratch/$kind-lower,upperdir=$scratch/$kind-upper,workdir=$scratch/$kind-work" "${!kind}"
done
mount --bind "$scratch/tmp" /tmp
cpio_source=$(sed -n 's/^CONFIG_INITRAMFS_SOURCE="\(.*\)"$/\1/p' "$reference/kernel.config")
[[ $cpio_source == /tmp/salami-userdata-boot.CFPRLg/userdata.cpio ]]
install -D -m 0400 "$scratch/userdata.cpio" "$cpio_source"
# Reproduce the original O= directory as well.  DWARF records that path
# for rebuilt objects and affects ld's GNU build ID even in a stripped Image.
mkdir "${cpio_source%/*}/obj"
mount --move "$obj" "${cpio_source%/*}/obj"
obj="${cpio_source%/*}/obj"
cp "$reference/kernel.config" "$obj/.config"
# The original #4 build set no global KBUILD_BUILD_* overrides.  Linux
# retained both the weak, blank version and the final, dated version.
# Limit the override for the temporary header to this private make run.
cat > "$scratch/weak-version.mk" <<'EOF'
init/utsversion-tmp.h: private KBUILD_BUILD_VERSION :=
init/utsversion-tmp.h: private KBUILD_BUILD_TIMESTAMP :=
EOF
make_args=(-C "$src" O="$obj" ARCH=arm64 LOCALVERSION= -j8)

build_image() {
    MAKEFILES="$scratch/weak-version.mk" make "${make_args[@]}" Image qcom/sm8550-oneplus-salami.dtb
    cmp "$obj/init/utsversion-tmp.h" "$scratch/obj-lower/init/utsversion-tmp.h"
    cmp "$obj/$dtb_rel" "$scratch/obj-lower/$dtb_rel"
    cmp "$obj/Module.symvers" "$scratch/obj-lower/Module.symvers"
    # Image regenerates vmlinux.symvers, not the full Module.symvers.
    awk '$3 == "vmlinux"' "$scratch/obj-lower/Module.symvers" | cmp - "$obj/vmlinux.symvers"
    cmp "$obj/include/config/kernel.release" "$scratch/obj-lower/include/config/kernel.release"
    gzip -dc "$obj/usr/initramfs_inc_data" | cmp - "$scratch/userdata.cpio"
    cat "$obj/$image_rel" "$obj/$dtb_rel" > "$obj/Image-dtb"
    SALAMI_BOOT_ONLY=1 sh "$pack" "$src" "$obj" "$1" "$2"
}

build_image "$scratch/baseline" exact-baseline
sha256sum "$scratch/baseline/boot.img" | cut -d' ' -f1 > "$out/rebuilt-baseline.sha256"
cmp "$scratch/baseline/kernel.config" "$reference/kernel.config"
cmp "$scratch/baseline/boot.img" "$reference/boot-userdata.img"
echo 'BASELINE_BOOT_IMAGE_BIT_IDENTICAL'

# Record the difference relative to the already patched installed source.
affected=(
    drivers/base/base.h
    drivers/ufs/host/ufs-qcom.c drivers/ufs/host/ufshcd-pltfrm.c
    drivers/ufs/core/ufshcd.c include/ufs/ufshcd.h
)
git -C "$src" apply --check "$clock_patch"
git -C "$src" apply "$clock_patch"
git -C "$src" apply --check "$runtime_patch"
git -C "$src" apply "$runtime_patch"
affected+=(drivers/interconnect/qcom/bcm-voter.c drivers/soc/qcom/rpmh-internal.h drivers/soc/qcom/rpmh-rsc.c drivers/soc/qcom/rpmh.c include/soc/qcom/rpmh.h)

for p in "${extra_patches[@]}"; do
    git -C "$src" apply --check "$p"
    git -C "$src" apply "$p"
done
for file in "${affected[@]}"; do
    diff -u --label "a/$file" --label "b/$file" "$scratch/src-lower/$file" "$src/$file" \
        || [[ $? == 1 ]]
done > "$out/candidate-source.diff"

# Build the package and both patch records with a private, disposable index.
new_file=drivers/base/deferred-probe.h
[[ ! -e "$scratch/src-lower/$new_file" && -f "$src/$new_file" ]]
export GIT_INDEX_FILE="$scratch/package.index"
git -C "$src" read-tree HEAD
git -C "$src" add -N -- "$new_file"
git -C "$src" diff --binary HEAD > "$out/candidate-full-source.patch"
grep -Fxq "+++ b/$new_file" "$out/candidate-full-source.patch"
diff -u --label /dev/null --label "b/$new_file" /dev/null "$src/$new_file" >> "$out/candidate-source.diff" || [[ $? == 1 ]]

base_cmdline=$(sed -n 's/^CONFIG_CMDLINE="\(.*\)"$/\1/p' "$reference/kernel.config")
[[ $base_cmdline == 'rdinit=/init loglevel=7 panic=10 oops=panic msm.separate_gpu_kms=1' ]]
grep -Fxq CONFIG_CMDLINE_FORCE=y "$reference/kernel.config"
cmdline="$base_cmdline ufs_qcom.salami_no_clk_scaling=1 ufs_qcom.salami_no_clk_gating=1 ufs_qcom.salami_no_runtime_pm=1 qcom_rpmh.salami_mm_stall_guard=1 salami_rpmh_mm_diag=1 qcom_rpmh.salami_mm_late_probe_retry=1 icc_bcm_voter.salami_mm_boot_floor=1"
"$src/scripts/config" --file "$obj/.config" --set-str CMDLINE "$cmdline"
extra="$repo/build/regression-20261212"
tool="$here/insert.py"
(cd "$extra/pair-mdss-1"; sha256sum -c --strict SHA256SUMS)
sha256sum "$tool" "$extra/module-handoff.sh" "$extra/pair-mdss-1/SHA256SUMS" >> "$out/inputs.sha256"
mv "$scratch/userdata.cpio" "$scratch/stock.cpio"
prepare=$repo/scripts/prepare-salami-mm-boot.py
v3=$extra/iris-installed/package-v3
sha256sum "$prepare" "$repo/scripts/initramfs/salami-mm-handoff.sh.in" "$v3/SHA256SUMS" "$repo/scripts/initramfs/userdata-root.sh" >> "$out/inputs.sha256"
python3 "$prepare" "$v3" "$extra/pair-mdss-1/candidate" "$obj/.config" "$scratch/handoff"
sh -n "$scratch/handoff"
python3 "$tool" "$scratch/stock.cpio" "$scratch/userdata.cpio" "$scratch/handoff"
cpio -it --quiet < "$scratch/userdata.cpio" > "$out/modules-initramfs-files.txt"
grep -vE '^etc/boot-(msm|qcom-iris)\.ko$' "$out/modules-initramfs-files.txt" | cmp - "$out/initramfs-files.txt"
cpio -i --quiet --to-stdout bin/userdata-root < "$scratch/userdata.cpio" > "$out/userdata-root.sh"
sh -n "$out/userdata-root.sh"
cmp "$scratch/handoff" "$out/userdata-root.sh"
cp "$extra/pair-mdss-1/SHA256SUMS" "$out/module-pair.sha256"
install -m 0400 "$scratch/userdata.cpio" "$cpio_source"
build_image "$scratch/candidate" mm-iris-v3
git -C "$src" diff --binary HEAD | cmp - "$out/candidate-full-source.patch"
unset GIT_INDEX_FILE
aarch64-linux-gnu-readelf -n "$obj/vmlinux" | awk '/Build ID:/ {print $3}' > "$out/gnu-build-id"
test "$(wc -l < "$out/gnu-build-id")" -eq 1
read -r note_offset note_size < <(aarch64-linux-gnu-readelf -SW "$obj/vmlinux" | awk '$2 == ".notes" {print $5, $6}')
[[ $note_offset =~ ^[0-9a-fA-F]+$ && $note_size =~ ^[0-9a-fA-F]+$ ]]
dd if="$obj/vmlinux" of="$out/kernel.notes" bs=1 skip="$((16#$note_offset))" count="$((16#$note_size))" status=none
test "$(stat -c %s "$out/kernel.notes")" -eq 84
aarch64-linux-gnu-nm -n "$obj/vmlinux" | grep -E ' (driver_deferred_probe_trigger|salami_mm_retry_probe_work|salami_mm_late_probe_retry)$' > "$out/retry-symbols.txt"
test "$(wc -l < "$out/retry-symbols.txt")" -eq 3
diff -u <(sed '/^CONFIG_CMDLINE=/d' "$reference/kernel.config") <(sed '/^CONFIG_CMDLINE=/d' "$obj/.config")
grep -Fxq "CONFIG_CMDLINE=\"$cmdline\"" "$obj/.config"
diff -u --label installed.kernel.config --label candidate.kernel.config "$reference/kernel.config" "$obj/.config" \
    > "$out/candidate-config.diff" || [[ $? == 1 ]]
cp "$obj/Module.symvers" "$out/Module.symvers"
cp "$obj/$dtb_rel" "$out/salami.dtb"
cp "$scratch/candidate/"{kernel.config,kernel-release.txt} "$out/"
cp "$scratch/candidate/evidence/avb.txt" "$out/candidate-avb-verify.txt"
mv "$scratch/candidate/boot.img" "$out/boot-userdata.img"
[[ $(stat -c %s "$out/boot-userdata.img") == 201326592 ]]
unpack "$out/boot-userdata.img" "$scratch/unpacked" > "$out/candidate-header.txt"
python3 "$AVBTOOL" info_image --image "$out/boot-userdata.img" > "$out/candidate-avb-info.txt"
cmp "$obj/Image-dtb" "$scratch/unpacked/kernel"
head -c "-$dtb_size" "$scratch/unpacked/kernel" > "$out/Image-userdata"
"$src/scripts/extract-ikconfig" "$out/Image-userdata" | cmp - "$out/kernel.config"
python3 "$extract_cpio" "$out/Image-userdata" "$scratch/check.cpio"
cmp "$scratch/check.cpio" "$scratch/userdata.cpio"
printf '%s  embedded-userdata.cpio\n' "$(sha256sum < "$scratch/check.cpio" | cut -d' ' -f1)" > "$out/initramfs.sha256"
printf '%s\n' "$cmdline" > "$out/candidate-cmdline.txt"
printf 'Unpacked kernel equals Image + retained DTB; embedded config and CPIO verified.\n' > "$out/payload-check.txt"

for item in salami.dtb Module.symvers candidate-source.diff candidate-cmdline.txt candidate-full-source.patch; do
    cmp "$out/$item" "$repo/build/rpmh-boot-pack-20261212/mm-pair-d-artifacts/$item"
done
umount "$obj" /tmp "$src"
sha256sum --strict -c "$out/inputs.sha256"
(cd "$out" && sha256sum -- * > SHA256SUMS && sha256sum --strict -c SHA256SUMS)
printf 'PACK_VERIFIED %s\n' "$out"
