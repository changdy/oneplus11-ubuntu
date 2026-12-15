#!/usr/bin/env bash
# Build the installed PHB110 boot image. Works entirely offline from a verified
# base and two AOSP repositories. Nothing here opens or writes a phone.
set -euo pipefail
umask 077
export LC_ALL=C TZ=Asia/Shanghai
lab=none
usb_trial=0
ssc_trial=0
guard_trial=0
if [[ $# == 5 && $4 == --lab && $5 =~ ^[ABCDEFG]$ ]]; then
    lab=$5
elif [[ $# == 4 && $4 == --usb-trial ]]; then
    usb_trial=1
elif [[ $# == 4 && $4 == --ssc-trial ]]; then
    ssc_trial=1
elif [[ $# == 4 && $4 == --guard-trial ]]; then
    guard_trial=1
elif [[ $# == 4 && $4 == --f11-usb ]]; then
    lab=F
    usb_trial=1
elif [[ $# == 4 && $4 == --f11-ncm ]]; then
    lab=F
    usb_trial=2
elif [[ $# != 3 ]]; then
    lab=invalid
fi
if [[ $lab == invalid || $EUID != 0 ]]; then
    echo 'Usage (Linux root): rebuild-phb110-boot.sh BASE AOSP_TOOLS NEW_OUTPUT [--lab A|B|C|D|E|F|G | --guard-trial | --usb-trial | --f11-usb | --f11-ncm | --ssc-trial]' >&2
    exit 2
fi
repo=$(cd -- "$(dirname -- "$0")/.." && pwd)
base=$(realpath -e -- "$1")
tools=$(realpath -e -- "$2")
out=$(realpath -m -- "$3")
ref=${SALAMI_REFERENCE:-$repo/references/oneplus11-mainline-linux}
work=/opt/salami-build/phosh-hardened-mdss-icc-modclk-20261210/work
for path in "$repo" "$base" "$out"; do
    [[ $path != "$work" && $path != "$work/"* && $path != /tmp/* && $path != *[,:]* ]]
done
expected_cc=$(sed -n 's/^CONFIG_CC_VERSION_TEXT="\(.*\)"$/\1/p' "$base/installed.config")
actual_cc=$(LC_ALL=C aarch64-linux-gnu-gcc --version | sed -n '1p')
if [[ -z $expected_cc || $actual_cc != "$expected_cc" ]]; then
    printf 'Exact PHB110 reconstruction requires %s, found %s\n' "$expected_cc" "$actual_cc" >&2
    exit 1
fi
mkdir -m 0700 -- "$out"
mkdir "$out/"{tools,modules,view,tmp}
mkdir "$out/view/"{kernel,kernel-build,initramfs}
(cd "$base"; sha256sum --strict -c - <<'SUMS'
e500d6b2177adeef601e4e53d24e8195cbc3cb652938a6712335627facd6bb57  stock.cpio
e0e790b4aea15eb3a0121d65952a8e38cde3d0fd0de465813f6ab95a8e76328c  installed.config
599ab78e39e4fd8c20a34825c9e546bc283f5c1f694f1bb9a2f508385eadfc64  work/kernel-build/.config
13129c224b44c36da990d51ea29ad0d63ab640b6e14620888dc1872c7c1625dd  work/kernel-build/Module.symvers
150f4551fe3f8f3118772d75a348bcd9d00a5c18d18afddc25448b40973524d7  work/kernel-build/arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dtb
SUMS
)
git -C "$ref" archive f0dde104e823232dd484c0087749482767492068 tools | tar -x -C "$out"
if (( guard_trial )); then
    gadget=rootfs/salami-device/usr/lib/salami/usb-gadget
    git -C "$ref" archive f0dde104e823232dd484c0087749482767492068 "$gadget" | tar -x -C "$out"
    patch --batch --forward -p1 -d "$out" < "$repo/patches/salami-usb-gadget-retry.patch"
    cp "$out/$gadget" "$out/usb-gadget"
    sh -n "$out/usb-gadget"
fi
patch --batch --forward -p1 -d "$out" < "$repo/patches/probe-image-only.patch"
git -C "$tools/mkbootimg" archive --prefix=mkbootimg/ 954bc3ead5e679005fddf3484d247f2557b3c2c9 | tar -x -C "$out/tools"
git -C "$tools/avb" archive --prefix=avb/ c92ce4cb9a1b6d20a1bc11b7e5864af9f78615bb avbtool.py | tar -x -C "$out/tools"
(cd "$out/tools"; sha256sum --strict -c - <<'SUMS'
8d6fac990f2d73766fd60f74fcd506ed9783f8c1752ed61fe19a8e07263ec48a  package-kernel.sh
37d84b3d162e0bc62e36c1f4e1c63c85ea0caa9f29be023eb2f8efe006ad948c  mkbootimg/mkbootimg.py
14dc8d6ec533f551ec05ffd9a986ced0fd1290a201f62c91dad329dd51dfe3ed  avb/avbtool.py
SUMS
)
# Use separate private overlays: the modules were built at the original
# absolute paths while the final Image was relinked at the userdata paths.
unshare --mount --propagation private bash -eu -o pipefail -s -- "$work" "$base" "$repo" "$out" "$lab" "$usb_trial" "$ssc_trial" "$guard_trial" <<'BUILD'
work=$1 base=$2 repo=$3 out=$4 lab=$5 usb_trial=$6 ssc_trial=$7 guard_trial=$8
export ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- KBUILD_BUILD_USER=root
KBUILD_BUILD_HOST=$(cat "$base/build-host")
[[ $KBUILD_BUILD_HOST =~ ^[a-zA-Z0-9.-]+$ ]]
export KBUILD_BUILD_HOST
unset KBUILD_BUILD_TIMESTAMP KBUILD_BUILD_VERSION
export MKBOOTIMG=$out/tools/mkbootimg/mkbootimg.py AVBTOOL=$out/tools/avb/avbtool.py
src=$work/kernel
obj=$work/kernel-build
dtb=arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dtb
mount --bind "$out/view" "$work"
mount --bind "$base/work/initramfs" "$work/initramfs"
mount -o remount,bind,ro "$work/initramfs"
mount --bind "$out/tmp" /tmp
overlay() {
    local name
    for name in kernel kernel-build; do
        mkdir "$out/$1-$name-"{upper,work}
        mount -t overlay overlay \
            -o "lowerdir=$base/work/$name,upperdir=$out/$1-$name-upper,workdir=$out/$1-$name-work" "$work/$name"
    done
}
apply() {
    local patch
    for patch in "$@"; do git -C "$src" apply "$repo/patches/$patch.patch"; done
}
check_symbols() {
    local expected=$1 actual=$2
    if [[ $lab == none ]]; then
        cmp "$expected" "$actual"
        return
    fi
    # One additional GPL notification from DPU to built-in ICC, no other ABI changes.
    awk -F '\t' '$2 == "salami_mm_frame_done" {
        if ($3 != "vmlinux" || $4 != "EXPORT_SYMBOL_GPL") exit 1
        n++; next
    } { print } END {if (n != 1) exit 1}' "$actual" | cmp "$expected" -
}
overlay modules
[[ $(git -C "$src" rev-parse HEAD^{tree}) == 96b2b129a6d82954c843d89fb82fee214516cb0b ]]
git -C "$src" diff --binary --abbrev=9 HEAD > "$out/base.patch"
(cd "$out"; echo '0f954f11cf27723c44ce7b6f93ac9ddc1724d32b8a23fcfd707624a54614b342  base.patch' | sha256sum -c -)
# Keep the interconnect changes. Only undo the previous MDSS implementation.
for patch in salami-mdss-probe-resume salami-mdss-icc-errors salami-mdss-runtime-hold; do
    git -C "$src" apply --reverse --include=drivers/gpu/drm/msm/msm_mdss.c "$repo/patches/$patch.patch"
done
apply salami-mdss-dsi-boot-fix salami-iris-icc-confirmed-vote
git -C "$src" diff --binary --abbrev=9 HEAD > "$out/modules.patch"
(cd "$out"; echo '0defb6a5bda34c1ed4ae897461b8b2c3d2be2e4cff7c48c0a5e4a6289f50f3b9  modules.patch' | sha256sum -c -)
if [[ $lab != none ]]; then
    apply salami-mm-history
    if [[ $lab != A ]]; then apply salami-mdss-checked-resume; fi
    if [[ $lab == [DEFG] ]]; then apply salami-msm-checked-commit; fi
    if [[ $lab == G ]]; then apply salami-mdss-reg-first; fi
    git -C "$src" add -N -- include/soc/qcom/salami-mm.h
    git -C "$src" diff --binary --abbrev=9 HEAD > "$out/lab-modules.patch"
    # modpost reads vmlinux.o even on a modules-only build. Refresh the
    # built-in definition before checking the new DPU import.
    make -C "$src" O="$obj" ARCH=arm64 LOCALVERSION= -j"${JOBS:-8}" vmlinux
fi
make -C "$src" O="$obj" ARCH=arm64 LOCALVERSION= -j"${JOBS:-8}" modules
check_symbols "$base/work/kernel-build/Module.symvers" "$obj/Module.symvers"
if [[ $lab != none ]]; then cp "$obj/Module.symvers" "$out/Module.symvers"; fi
for mod in drivers/gpu/drm/msm/msm.ko drivers/media/platform/qcom/iris/qcom-iris.ko; do
    aarch64-linux-gnu-strip --strip-debug -o "$out/modules/${mod##*/}" "$obj/$mod"
done
if [[ $lab != none ]]; then
    (cd "$out"; sha256sum modules/*.ko)
fi
umount "$obj" "$src"
overlay image
cpio=/tmp/salami-userdata-boot.CFPRLg/userdata.cpio
install -D -m 0400 "$base/stock.cpio" "$cpio"
mkdir /tmp/salami-userdata-boot.CFPRLg/obj
mount --move "$obj" /tmp/salami-userdata-boot.CFPRLg/obj
obj=/tmp/salami-userdata-boot.CFPRLg/obj
cp "$base/installed.config" "$obj/.config"
export KBUILD_BUILD_TIMESTAMP='Thu Dec 10 14:33:41 CST 2026' KBUILD_BUILD_VERSION=4
# Retain the original blank weak version string and dated final string.
printf '%s\n' 'init/utsversion-tmp.h: private KBUILD_BUILD_VERSION :=' \
    'init/utsversion-tmp.h: private KBUILD_BUILD_TIMESTAMP :=' > "$out/weak.mk"
link_boot() {
    MAKEFILES="$out/weak.mk" make -C "$src" O="$obj" ARCH=arm64 LOCALVERSION= \
        -j"${JOBS:-8}" Image qcom/sm8550-oneplus-salami.dtb
    gzip -dc "$obj/usr/initramfs_inc_data" | cmp - "$cpio"
    if [[ $1 == ssc-trial ]]; then
        # Only the new sleepstate entry may differ in the boot device tree.
        dtc=$obj/scripts/dtc/dtc
        "$dtc" -q -I dtb -O dts "$base/work/kernel-build/$dtb" > "$out/installed.dts"
        "$dtc" -q -I dtb -O dts "$obj/$dtb" > "$out/ssc.dts"
        python3 - "$out/installed.dts" "$out/ssc.dts" <<'PY'
import sys
from pathlib import Path
old, new = (Path(path).read_bytes() for path in sys.argv[1:])
node = (b'\n\t\tsleepstate {\n\t\t\tqcom,entry-name = "sleepstate";\n'
        b'\t\t\t#qcom,smem-state-cells = <0x01>;\n\t\t};\n')
adsp = new.split(b'\n\tsmp2p-adsp {\n', 1)[1].split(b'\n\t};', 1)[0] + b'\n'
if node not in adsp or new.count(node) != 1 or new.replace(node, b'') != old:
    sys.exit('Unexpected change outside the ADSP sleepstate entry')
PY
    else
        cmp "$base/work/kernel-build/$dtb" "$obj/$dtb"
    fi
    if [[ $1 == baseline || $lab == none ]]; then
        awk '$3 == "vmlinux"' "$base/work/kernel-build/Module.symvers" | cmp - "$obj/vmlinux.symvers"
    else
        awk '$3 == "vmlinux"' "$out/Module.symvers" | cmp - "$obj/vmlinux.symvers"
    fi
    cat "$obj/arch/arm64/boot/Image" "$obj/$dtb" > "$obj/Image-dtb"
    SALAMI_BOOT_ONLY=1 sh "$out/tools/package-kernel.sh" "$src" "$obj" "$out/$1" "$1"
}
link_boot baseline
(cd "$out"; echo '258aa4ad2c94a1ada036c9422b91acc6243639c0ccc3e90c02246b15ef62a18b  baseline/boot.img' | sha256sum -c -)
apply salami-ufs-boot-guard salami-ufs-runtime-guard salami-rpmh-mm-stall-guard \
    salami-rpmh-bcm-stall-preflight salami-rpmh-mm-boot-retry salami-mm-boot-continuity
git -C "$src" add -N -- drivers/base/deferred-probe.h
git -C "$src" diff --binary --abbrev=9 HEAD > "$out/kernel.patch"
(cd "$out"; echo 'fb242e7ce736dd9beca71bb4f5227c337ae76bca5359dc57b025784dbcf0a776  kernel.patch' | sha256sum -c -)
if [[ $lab != none ]]; then
    apply salami-mm-history salami-mm-history-votes
    if [[ $lab == C ]]; then apply salami-mm-frame-handoff; fi
    if [[ $lab == E ]]; then apply salami-mm0-idle-window; fi
    if [[ $lab == F ]]; then apply salami-mm0-runtime-min; fi
    if [[ $lab == G ]]; then apply salami-mm-history-cn1; fi
    git -C "$src" add -N -- include/soc/qcom/salami-mm.h
    git -C "$src" diff --binary --abbrev=9 HEAD > "$out/lab-kernel.patch"
fi
cmdline=$(sed -n 's/^CONFIG_CMDLINE="\(.*\)"$/\1/p' "$base/installed.config")
cmdline+=' ufs_qcom.salami_no_clk_scaling=1 ufs_qcom.salami_no_clk_gating=1'
cmdline+=' ufs_qcom.salami_no_runtime_pm=1 qcom_rpmh.salami_mm_stall_guard=1'
cmdline+=' salami_rpmh_mm_diag=1 qcom_rpmh.salami_mm_late_probe_retry=1 icc_bcm_voter.salami_mm_boot_floor=1'
"$src/scripts/config" --file "$obj/.config" --set-str CMDLINE "$cmdline"
v3=$repo/config/phb110-iris-v3
if [[ $lab != none ]]; then
    python3 "$repo/scripts/prepare-phb110-lab.py" "$lab" "$v3" "$out" "$obj/.config" "$base/stock.cpio"
else
    python3 "$repo/scripts/prepare-salami-mm-boot.py" "$v3" "$out/modules" "$obj/.config" "$out/handoff" \
        --stock "$base/stock.cpio"
    python3 "$repo/scripts/phb110-initramfs.py" assemble "$base/stock.cpio" "$out/modules" "$out/handoff" "$out/fixed.cpio"
fi
sh -n "$out/handoff"
install -m 0400 "$out/fixed.cpio" "$cpio"
usb_changes() {
    apply salami-usb-soft-connect salami-usb-831-device
    git -C "$src" diff --binary HEAD -- drivers/usb/gadget/udc/core.c \
        drivers/phy/qualcomm/phy-qcom-eusb2-repeater.c > "$out/usb.patch"
    if (( usb_trial == 2 )); then
        grep -Fxq CONFIG_USB_F_NCM=y "$obj/.config"
        grep -Fxq CONFIG_USB_U_ETHER=y "$obj/.config"
        apply salami-usb-ncm-flush
        git -C "$src" diff --binary HEAD -- drivers/usb/gadget/function/f_ncm.c > "$out/ncm.patch"
    fi
}
if [[ $lab != none ]]; then
    if (( usb_trial )); then
        [[ $lab == F ]]
        link_boot original-F
        (cd "$out"; sha256sum --strict -c - <<'SUMS'
395c5158a074ff128c019528861f774d0505a6ba69379d807fcfbb4e62e2ab45  original-F/boot.img
629297b6682c04ce935b98721fb5e056442b044f318c1c95679e72a7a825ac74  lab-kernel.patch
7b7b8917c5aee577e3f2d86673355e65c52f4c81cd72fc10323f5d56fb7597e5  lab-modules.patch
SUMS
        )
        usb_changes
    fi
    link_boot "lab-$lab"
    artifact="$out/lab-$lab"
    [[ $(stat -c %s "$artifact/boot.img") == 201326592 ]]
    grep -Fq 'boot: Successfully verified' "$artifact/evidence/avb.txt"
    (cd "$artifact"; echo '642194e76141b0d49d696bd4f4acef56718d575f36fdf14d2edb83bfa4e03349  kernel.config' | sha256sum -c -)
    aarch64-linux-gnu-objcopy --dump-section .notes="$out/kernel.notes" "$obj/vmlinux" "$out/tmp/vmlinux-copy"
    cp "$obj/$dtb" "$out/salami.dtb"
    for elf in "$obj/vmlinux" "$out/modules/msm.ko" "$out/modules/qcom-iris.ko"; do
        printf '%s ' "${elf##*/}"
        aarch64-linux-gnu-readelf -n "$elf" | awk '/Build ID:/{print $3}'
    done > "$out/build-ids"
    exit 0
fi
link_boot repaired
(cd "$out/repaired"; sha256sum --strict -c - <<'SUMS'
642194e76141b0d49d696bd4f4acef56718d575f36fdf14d2edb83bfa4e03349  kernel.config
cf08fba56d73bfd83775a9b5024257a1fdabde0c12818faf3844eca1898d2071  boot.img
SUMS
)
if (( usb_trial || ssc_trial || guard_trial )); then
    # Keep the verified recovery image intact. These trials reuse its modules.
    if (( guard_trial )); then
        trial=guard-trial
        python3 "$repo/scripts/prepare-salami-mm-boot.py" "$v3" "$out/modules" "$obj/.config" "$out/guard-handoff"
        sh -n "$out/guard-handoff"
        python3 "$repo/scripts/phb110-initramfs.py" guard-trial "$base/stock.cpio" "$out/modules" \
            "$out/guard-handoff" "$out/usb-gadget" "$out/guard.cpio"
        install -m 0400 "$out/guard.cpio" "$cpio"
    elif (( ssc_trial )); then
        trial=ssc-trial
        grep -Fxq CONFIG_QCOM_SMP2P=y "$obj/.config"
        grep -Fxq CONFIG_QCOM_Q6V5_PAS=y "$obj/.config"
        apply salami-ssc-early-trial
        cp "$repo/patches/salami-ssc-early-trial.patch" "$out/ssc.patch"
    else
        trial=usb-trial
        usb_changes
    fi
    link_boot "$trial"
    cmp "$out/repaired/kernel.config" "$out/$trial/kernel.config"
    [[ $(stat -c %s "$out/$trial/boot.img") == 201326592 ]]
    grep -Fq 'boot: Successfully verified' "$out/$trial/evidence/avb.txt"
    aarch64-linux-gnu-objcopy --dump-section .notes="$out/kernel.notes" "$obj/vmlinux" "$out/tmp/vmlinux-copy"
    cp "$obj/$dtb" "$out/salami.dtb"
fi
BUILD
cd "$out"
if [[ $lab != none ]]; then
    sha256sum base.patch modules.patch kernel.patch lab-*.patch modules/*.ko fixed.cpio handoff \
        Module.symvers kernel.notes build-ids salami.dtb lab-"$lab"/{kernel.config,boot.img} > SHA256SUMS
    if (( usb_trial )); then
        # Bind the manual F1.1 runtime window to this kernel only. Leave the
        # original policy, hold service and original F entry point intact.
        if (( usb_trial == 2 )); then
            notes=$(sha256sum kernel.notes | cut -d' ' -f1)
            sed "s/^NOTES = \"40bb91da39d468706168dfb2e33a7eae4eedec4d47abec746e3756ee6dacff29\"$/NOTES = \"$notes\"/" \
                "$repo/scripts/phb110-mdss-idle.py" > phb110-mdss-idle.py
            sha256sum --strict -c "$repo/config/phb110-f11-ncm.sha256"
            sha256sum original-F/boot.img usb.patch ncm.patch lab-F/Image phb110-mdss-idle.py >> SHA256SUMS
            echo "F1.1 + USB NCM candidate: $out/lab-F/boot.img"
            exit 0
        fi
        sha256sum --strict -c - <<'SUMS'
f4f42a3ec18c5a41f7bfad634749f4fd45a4bc35b90457eff9a8d89e45893560  lab-F/boot.img
6e8c5b38cf0d8e0afc3ef6204c067dd0a9fd45e10798720636e9043ce4bcf08c  kernel.notes
502c286097965298e460b7e9d8006ef2e0f91a53c73918cd4a149d4e7f06fc69  usb.patch
SUMS
        (cd "$repo"; echo 'c046d3790c320882939d4bcf2e4b0c973c24193ac699f8464f1a3c1c8bc613a5  scripts/phb110-mdss-idle.py' | sha256sum -c -)
        sed 's/^NOTES = "40bb91da39d468706168dfb2e33a7eae4eedec4d47abec746e3756ee6dacff29"$/NOTES = "6e8c5b38cf0d8e0afc3ef6204c067dd0a9fd45e10798720636e9043ce4bcf08c"/' \
            "$repo/scripts/phb110-mdss-idle.py" > phb110-mdss-idle.py
        echo '05030796e3c5becf13492ddf7f8da47485a61046a0d0f282ee7e2dd7a7784274  phb110-mdss-idle.py' | sha256sum -c -
        sha256sum original-F/boot.img usb.patch lab-F/Image phb110-mdss-idle.py >> SHA256SUMS
        echo "Combined F1.1 + USB candidate: $out/lab-F/boot.img"
        exit 0
    fi
    echo "Offline PHB110 experiment $lab (unverified on hardware): $out/lab-$lab/boot.img"
    exit 0
fi
sha256sum base.patch modules.patch kernel.patch modules/*.ko fixed.cpio handoff repaired/{kernel.config,boot.img} > SHA256SUMS
echo "Verified installed boot_a image: $out/repaired/boot.img"
if (( guard_trial )); then
    (cd "$repo"; sha256sum scripts/{rebuild-phb110-boot.sh,phb110-initramfs.py,prepare-salami-mm-boot.py} \
        scripts/initramfs/{ufs-trial-init.sh,userdata-root.sh,salami-mm-handoff.sh.in} \
        patches/salami-usb-gadget-retry.patch) > inputs.sha256
    sha256sum guard.cpio guard-handoff usb-gadget inputs.sha256 kernel.notes salami.dtb \
        guard-trial/{kernel.config,Image,boot.img} >> SHA256SUMS
    echo "Offline PHB110 initramfs trial (unverified on hardware): $out/guard-trial/boot.img"
elif (( usb_trial )); then
    sha256sum usb.patch kernel.notes salami.dtb usb-trial/{kernel.config,Image,boot.img} >> SHA256SUMS
    echo "Offline PHB110 USB trial (unverified on hardware): $out/usb-trial/boot.img"
elif (( ssc_trial )); then
    sha256sum ssc.patch kernel.notes salami.dtb installed.dts ssc.dts ssc-trial/{kernel.config,Image,boot.img} >> SHA256SUMS
    echo "Offline PHB110 SSC trial (unverified on hardware): $out/ssc-trial/boot.img"
fi
