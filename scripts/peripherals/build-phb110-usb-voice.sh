#!/usr/bin/env bash
# Offline temporary boot. Stock, guard and USB builds are immutable lower layers.
set -euo pipefail
umask 077
usage() {
    echo "Usage: $0 BASE GUARD USB VOICE_INPUTS INSTALLED_DEBS NEW_OUTPUT [--full MODULE_BUILD [--irq-watch|--irq-split [--server-trial EXTRAS UPPER]]]" >&2
    exit 2
}
[[ $EUID == 0 ]] || usage
case $# in
    6) ;;
    8) [[ $7 == --full ]] || usage ;;
    9) [[ $7 == --full && ( $9 == --irq-watch || $9 == --irq-split ) ]] || usage ;;
    12) [[ $7 == --full && $9 == --irq-split && ${10} == --server-trial ]] || usage ;;
    *) usage ;;
esac
repo=$(cd "$(dirname "$0")/../.." && pwd)
base=$(realpath -e "$1")
guard=$(realpath -e "$2")
usb=$(realpath -e "$3")
voice=$(realpath -e "$4")
archive=$(realpath -e "$5")
out=$(realpath -m "$6")
full=
server=()
irq_trial=${9:-}
if [[ $# -ge 8 ]]; then
    full=$(realpath -e "$8")
    [[ $out != "$full"* ]]
    if [[ $# == 12 ]]; then
        extras=$(realpath -e "${11}")
        upper=$(realpath -e "${12}")
        [[ $out != "$extras"* && $out != "$upper"* ]]
        cmp "$repo/config/phosh-server.config" "$full/server.config"
        cmp "$full/SHA256SUMS" "$extras/modules.sha256"
        for dir in "$extras" "$upper"; do
            (cd "$dir"; sha256sum --strict --quiet -c SHA256SUMS)
        done
        server=("$extras" "$upper")
    else
        [[ ! -e $full/server.config ]] || usage
    fi
fi
work=/opt/salami-build/phosh-hardened-mdss-icc-modclk-20261210/work
for path in "$repo" "$base" "$guard" "$usb" "$voice" "$archive" "$out" "$full"; do
    [[ $path != "$work"* && $path != /tmp/* && $path != *[,:]* ]]
done
for path in "$base" "$guard" "$usb" "$voice" "$archive"; do [[ $out != "$path"* ]]; done
cd "$repo"
export LC_ALL=C TZ=Asia/Shanghai PYTHONDONTWRITEBYTECODE=1 SOURCE_DATE_EPOCH=1797292800
export ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-
(cd "$usb"; echo 'dad1a116f95d19e3ae10fd4b0dcf0a38554cbfc24a881834fea0ff0bdd9a6835  SHA256SUMS' | sha256sum -c -)
(cd "$voice"
 sha256sum --strict --quiet -c SHA256SUMS
 echo '2d76a3813e222250539be010031684c68205fe34abeef8af27cd16c0a23aa9b7  format/salami-voice-format.ko' | sha256sum -c -)
sha256sum --strict --quiet -c "$voice/inputs.sha256"
(cd "$guard"; echo '150bb71216ae0cf533a55db1f98c6703f35b08fb3425773e3fbca38ea89d844c  SHA256SUMS' | sha256sum -c -
 sha256sum --strict -c - <<'SUMS'
8d6fac990f2d73766fd60f74fcd506ed9783f8c1752ed61fe19a8e07263ec48a  tools/package-kernel.sh
37d84b3d162e0bc62e36c1f4e1c63c85ea0caa9f29be023eb2f8efe006ad948c  tools/mkbootimg/mkbootimg.py
14dc8d6ec533f551ec05ffd9a986ced0fd1290a201f62c91dad329dd51dfe3ed  tools/avb/avbtool.py
SUMS
)
for dir in "$guard" "$usb"; do
    (cd "$dir"; sha256sum --strict --quiet -c SHA256SUMS)
    sha256sum --strict --quiet -c "$dir/inputs.sha256"
done
(cd "$base/work/kernel-build"
 echo '13129c224b44c36da990d51ea29ad0d63ab640b6e14620888dc1872c7c1625dd  Module.symvers' | sha256sum -c -)
grep -Fxq "CONFIG_CC_VERSION_TEXT=\"$(aarch64-linux-gnu-gcc --version | sed -n '1p')\"" "$usb/guard-trial/kernel.config"
mkdir "$out"
mkdir "$out"/{tmp,view,modules}
mkdir "$out/view"/{kernel,kernel-build,initramfs}
cp "${full:-$usb}"/modules/*.ko "$out/modules"
cp "$usb/usb-gadget" "$out"
py=$repo/scripts/peripherals/phb110-voice-pair.py
(sha256sum scripts/{peripherals/{build-phb110-usb-voice.sh,phb110-voice-pair.py,prepare-phb110-voice.sh,package-phb110-voice.sh,package-voice-handoff.sh},initramfs/usb-voice-stage.sh}
 cat "$guard/inputs.sha256" "$usb/inputs.sha256" "$voice/inputs.sha256" "$voice/modules/inputs.sha256" "$voice/uplink/inputs.sha256"
) > "$out/inputs.sha256"
if [[ -n $full ]]; then
    (cd "$full"; sha256sum --strict --quiet -c SHA256SUMS tree.sha256)
    sha256sum --strict --quiet -c "$full/inputs.sha256"
    (cat "$full/inputs.sha256"
     sha256sum scripts/{peripherals/prepare-phb110-full.py,initramfs/full-modules.sh.in,prepare-phb110-lab.py,phb110-mdss-idle.py} \
        patches/{salami-mm-history-votes,salami-mm0-runtime-min}.patch) >> "$out/inputs.sha256"
    if [[ -n $irq_trial ]]; then
        sha256sum patches/salami-rpmh-irq-watch.patch scripts/initramfs/phb110-irq.sh >> "$out/inputs.sha256"
    fi
    if (( ${#server[@]} )); then
        (cat "$extras/inputs.sha256" "$upper/inputs.sha256"
         sha256sum scripts/initramfs/split-server.sh.in) >> "$out/inputs.sha256"
        sha256sum --strict --quiet -c "$out/inputs.sha256"
        cp "$upper/server-packages.tsv" "$out/"
        cp "$upper/SHA256SUMS" "$out/upper.sha256"
        cp "$extras/SHA256SUMS" "$out/extras.sha256"
    fi
    python3 scripts/peripherals/prepare-phb110-full.py "$base" "$usb" "$voice" "$archive" "$out" "$full" ${irq_trial:+"$irq_trial"} "${server[@]}"
else
    python3 "$py" stage "$usb" "$voice" "$archive" "$out"
fi
python3 "$py" pair "$out" usb "$usb/kernel.notes"
unshare --mount --propagation private bash -euo pipefail -s -- \
    "$work" "$base" "$guard" "$usb" "$voice" "$out" "$py" "$full" "$irq_trial" <<'BUILD'
work=$1 base=$2 guard=$3 usb=$4 voice=$5 out=$6 py=$7 full=$8 irq_trial=$9
mount --bind "$out/view" "$work"
mount --bind "$base/work/initramfs" "$work/initramfs"
mount -o remount,bind,ro "$work/initramfs"
mount --bind "$out/tmp" /tmp
for name in kernel kernel-build; do
    mkdir "$out/$name-"{upper,work}
    mount -t overlay overlay \
      -o "lowerdir=$usb/$name-upper:$guard/image-$name-upper:$base/work/$name,upperdir=$out/$name-upper,workdir=$out/$name-work" "$work/$name"
done
src=$work/kernel
obj=/tmp/salami-userdata-boot.CFPRLg/obj
mkdir -p "$obj"
mount --move "$work/kernel-build" "$obj"
[[ $(git -C "$src" rev-parse HEAD^{tree}) == 96b2b129a6d82954c843d89fb82fee214516cb0b ]]
git -C "$src" diff --binary HEAD -- drivers/phy drivers/usb | cmp - "$usb/usb-recovery.patch"
git -C "$src" diff --binary --abbrev=9 HEAD -- . ':!drivers/phy' ':!drivers/usb' | cmp - "$guard/kernel.patch"
cmp "$obj/arch/arm64/boot/Image" "$usb/kernel-build-upper/arch/arm64/boot/Image"
cat "$obj/arch/arm64/boot/Image" "$usb/salami.dtb" | cmp - "$usb/guard-trial/Image"
cmp "$usb/guard-trial/kernel.config" "$obj/.config"
install -m 0400 "$out/guard.cpio" "${obj%/*}/userdata.cpio"
grep -Fxq 'CONFIG_ARM64_FDT_HANDOFF=y' "$obj/.config"
grep -Fxq 'CONFIG_BUILTIN_DTB_NAME="qcom/sm8550-oneplus-salami"' "$obj/.config"
python3 "$py" reserve "$src/arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dts"
export KBUILD_BUILD_USER=root KBUILD_BUILD_VERSION=4 KBUILD_BUILD_TIMESTAMP='Thu Dec 10 14:33:41 CST 2026'
KBUILD_BUILD_HOST=$(cat "$base/build-host")
[[ $KBUILD_BUILD_HOST =~ ^[a-zA-Z0-9.-]+$ ]]
export KBUILD_BUILD_HOST
printf '%s\n' 'init/utsversion-tmp.h: private KBUILD_BUILD_VERSION :=' \
    'init/utsversion-tmp.h: private KBUILD_BUILD_TIMESTAMP :=' > "$out/weak.mk"
# Image already builds the embedded DTB. A second parallel DTB goal can
# truncate the same preprocessed DTS while the first dtc is reading it.
grep -Fxq CONFIG_GENERIC_BUILTIN_DTB=y "$obj/.config"
expected=$usb/guard-trial/kernel.config
if [[ -n $full ]]; then
    repo=$PWD
    for patch in salami-mm-history salami-mm-history-votes salami-mm0-runtime-min; do
        git -C "$src" apply "$repo/patches/$patch.patch"
    done
    git -C "$src" add -N -- include/soc/qcom/salami-mm.h
    git -C "$src" diff --binary --abbrev=9 HEAD -- . ':!drivers/phy' ':!drivers/usb' \
        ':!arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dts' > "$out/lab-kernel.patch"
    (cd "$out"; echo '629297b6682c04ce935b98721fb5e056442b044f318c1c95679e72a7a825ac74  lab-kernel.patch' | sha256sum -c -)
    if [[ -n $irq_trial ]]; then
        git -C "$src" apply "$repo/patches/salami-rpmh-irq-watch.patch"
        printf '%s\n' "$irq_trial" > "$out/irq-trial"
    fi
    fragments=("$repo/config/docker-netfilter.config")
    if [[ -f $out/upper.sha256 ]]; then fragments+=("$full/server.config"); fi
    (cd "$obj"; "$src/scripts/kconfig/merge_config.sh" -m .config "${fragments[@]}")
    make -s -C "$src" O="$obj" LOCALVERSION= olddefconfig
    config() { sed -E '/^CONFIG_(CMDLINE|INITRAMFS_SOURCE)=/d' "$1"; }
    diff -u <(config "$full/kernel.config") <(config "$obj/.config")
    diff -u <(grep -E '^CONFIG_(CMDLINE|INITRAMFS_SOURCE)=' "$expected") <(grep -E '^CONFIG_(CMDLINE|INITRAMFS_SOURCE)=' "$obj/.config")
    expected=$out/full-guard/kernel.config
    cp "$obj/.config" "$expected"
fi
MAKEFILES="$out/weak.mk" make -s -C "$src" O="$obj" LOCALVERSION= -j"${JOBS:-6}" Image
gzip -dc "$obj/usr/initramfs_inc_data" | cmp - "$out/guard.cpio"
cmp "$expected" "$obj/.config"
if [[ -n $full ]]; then
    awk '$3=="vmlinux"' "$full/Module.symvers" | cmp - "$obj/vmlinux.symvers"
    grep -q $'\tsalami_mm_frame_done\tvmlinux\tEXPORT_SYMBOL_GPL' "$obj/vmlinux.symvers"
fi
for table in "$base/work/kernel-build/Module.symvers" "$voice/modules/Module.symvers"; do
    if [[ -n $full ]]; then
        # Only display/netfilter and, in the server trial, routing and UDP tunnel exports.
        allowed='salami_mm_frame_done|fib6_lookup|icmp_ndo_send|icmpv6_ndo_send'
        if [[ -f $out/upper.sha256 ]]; then
            allowed+='|__fib_lookup|fib4_rule_default|fib6_get_table|fib6_new_table|fib6_rule_default'
            allowed+='|fib_delrule|fib_new_table|fib_newrule|udp_tunnel_update_gro_lookup|udp_tunnel_update_gro_rcv'
        fi
        awk -v allowed="^($allowed)$" '$2 !~ allowed' \
            "$obj/vmlinux.symvers" | cmp - <(awk '$3=="vmlinux"' "$table")
    else
        awk '$3=="vmlinux"' "$table" | cmp - "$obj/vmlinux.symvers"
    fi
done
cp "$obj/vmlinux.symvers" "$out/"
aarch64-linux-gnu-objcopy --dump-section .notes="$out/kernel.notes" "$obj/vmlinux" "$out/tmp/vmlinux-copy"
python3 "$py" pair "$out" combined "$out/kernel.notes"
python3 "$py" finish "$obj/scripts/dtc" "$usb/salami.dtb" "$obj" "$out"
export MKBOOTIMG=$guard/tools/mkbootimg/mkbootimg.py AVBTOOL=$guard/tools/avb/avbtool.py
SALAMI_BOOT_ONLY=1 sh "$guard/tools/package-kernel.sh" "$src" "$obj" "$out/guard-trial" usb-voice
grep -Fq 'boot: Successfully verified' "$out/guard-trial/evidence/avb.txt"
[[ $(stat -c %s "$out/guard-trial/boot.img") == 201326592 ]]
BUILD
sha256sum --strict --quiet -c "$out/inputs.sha256"
(cd "$out"; sha256sum inputs.sha256 installed.sha256 guard.cpio guard-handoff usb-gadget salami.dtb \
    kernel.notes vmlinux.symvers modules/*.ko {usb,combined}/{SHA256SUMS,pair,runtime.sha256,*.deb} \
    guard-trial/{boot.img,kernel.config,Image} > SHA256SUMS
 if [[ -n $full ]]; then
    notes=$(sha256sum kernel.notes | cut -d' ' -f1)
    sed "s/^NOTES = \"40bb91da39d468706168dfb2e33a7eae4eedec4d47abec746e3756ee6dacff29\"$/NOTES = \"$notes\"/" \
        "$repo/scripts/phb110-mdss-idle.py" > phb110-mdss-idle.py
    grep -Fxq "NOTES = \"$notes\"" phb110-mdss-idle.py
    cp "$full/tree.sha256" full-modules.sha256
    sha256sum lab-kernel.patch full-modules.sha256 phb110-mdss-idle.py >> SHA256SUMS
     if [[ -n $irq_trial ]]; then sha256sum irq-trial >> SHA256SUMS; fi
     if [[ -f upper.sha256 ]]; then
         sha256sum server-packages.tsv upper.sha256 extras.sha256 build-id.txt >> SHA256SUMS
     fi
 fi
 grep -E '(boot.img|kernel.notes)$' SHA256SUMS)
echo "Built an isolated USB/voice trial. No device operations."
