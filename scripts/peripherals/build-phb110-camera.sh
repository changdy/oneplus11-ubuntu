#!/usr/bin/env bash
# Offline PHB110 camera lab. Optional RAM payload is built separately from
# the QEMU fixtures. This script never connects to the phone.
set -euo pipefail
umask 077
perf=
still=0
cal=0
soak=0
if [[ ${4:-} == --ram-cal && $# == 4 ]]; then
    cal=1
    perf=fast
    set -- "$1" "$2" "$3" --ram-aux
elif [[ ${4:-} == --ram-still && $# == 4 ]]; then
    still=1
    perf=fast
    set -- "$1" "$2" "$3" --ram-aux
elif [[ ${4:-} == --ram-soak && $# == 4 ]]; then
    soak=1
    perf=fast
    set -- "$1" "$2" "$3" --ram-aux
elif [[ ${4:-} =~ ^--ram-(perf|latency|fast)$ && $# == 4 ]]; then
    perf=${4#--ram-}
    set -- "$1" "$2" "$3" --ram-aux
fi
aux=${PHB110_AUX_SENSORS:-s5k3p9 imx581 imx709}
if [[ ${4:-} == --ram-aux && $# == 4 ]]; then
    [[ $aux =~ ^(s5k3p9|imx581|imx709)(\ (s5k3p9|imx581|imx709)){0,2}$ ]]
    [[ $(printf '%s\n' $aux | sort | uniq -d) == "" ]]
    set -- "$1" "$2" "$3" --ram-stop
else
    aux=
fi
[[ ( $# == 3 || ( $# == 4 && $4 =~ ^--ram(-(salami|rx|rdi|lite|rup|refill|stream|stop))?$ ) ) && $EUID == 0 ]] || {
    echo "Usage: $0 BASE1 STABLE_DIR NEW_LINUX_OUTPUT [--ram|--ram-salami|--ram-rx|--ram-rdi|--ram-lite|--ram-rup|--ram-refill|--ram-stream|--ram-stop|--ram-aux|--ram-perf|--ram-latency|--ram-fast|--ram-still|--ram-cal|--ram-soak]" >&2
    exit 2
}
cd "$(dirname "$0")/../.."
repo=$PWD
base=$(realpath -e "$1")
stable=$(realpath -e "$2")
out=$(realpath -m "$3")
work=/opt/salami-build/phosh-hardened-mdss-icc-modclk-20261210/work
for path in "$base" "$stable" "$repo" "$out"; do
    [[ $path != /tmp/* && $path != "$work"* && $path != *[,:[:space:]]* ]]
done
[[ $out != "$base"* && $out != "$stable"* && $out != /mnt/* ]]
export ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- LC_ALL=C TZ=Asia/Shanghai
export PYTHONDONTWRITEBYTECODE=1
ref=37cf951f1d4771248b9f2a88a5d264e7b994468b
obj=/tmp/salami-userdata-boot.CFPRLg/obj
lab=scripts/probes/imx890
mkdir "$out"
mkdir "$out"/{view,tmp,root,modules,fixture}
mkdir "$out"/view/{kernel,kernel-build}
sha256sum "$lab"/*.{sh,c,py} scripts/peripherals/{build-phb110-camera.sh,phb110-voice-pair.py} \
    scripts/initramfs/reboot-fastboot.c \
    patches/{salami-imx890-power-up,phb110-imx890-cphy,phb110-imx890-salami-tables,phb110-imx890-salami-mode,phb110-imx890-rx,phb110-imx890-rdi,phb110-imx890-rup,phb110-imx890-refill,phb110-imx890-stream,phb110-imx890-stop}.patch \
    config/salami-camera-trial.dtsi > "$out/inputs.sha256"
if [[ -n $aux ]]; then
    sha256sum drivers/camera/phb110-aux/*.{py,c} patches/phb110-camera-aux.patch \
        config/salami-camera-aux.dtsi references/oneplus-negroni-arch-linux/scripts/inspect-camera-sensormodule.py >> "$out/inputs.sha256"
fi
if [[ -n $perf ]]; then
    sha256sum patches/phb110-camera-perf.patch >> "$out/inputs.sha256"
fi
if [[ $cal == 1 || $still == 1 || $soak == 1 ]]; then
    sha256sum drivers/camera/phb110-vcm/phb110-vcm.c drivers/camera/phb110-vcm/Kbuild patches/phb110-camera-latency.patch patches/phb110-cci-fix.patch >> "$out/inputs.sha256"
fi
if [[ $cal == 1 ]]; then
    sha256sum "$lab/cal-vcm.c" >> "$out/inputs.sha256"
fi
if [[ $still == 1 ]]; then
    sha256sum tools/camera/still.c >> "$out/inputs.sha256"
fi
(cd "$stable"
 sha256sum --strict -c - <<'SUM'
150bb71216ae0cf533a55db1f98c6703f35b08fb3425773e3fbca38ea89d844c  guard/SHA256SUMS
dad1a116f95d19e3ae10fd4b0dcf0a38554cbfc24a881834fea0ff0bdd9a6835  usb/SHA256SUMS
53667c6dcfaf8eaa79d563e4b95f5141444bd31bcbeacc9a735f90fe42fbb381  link6/SHA256SUMS
SUM
 for part in guard usb link6; do (cd "$part"; sha256sum --strict --quiet -c SHA256SUMS); done)
(cd "$base/work/kernel-build"
 echo '13129c224b44c36da990d51ea29ad0d63ab640b6e14620888dc1872c7c1625dd  Module.symvers' | sha256sum -c -)
grep -Fxq "CONFIG_CC_VERSION_TEXT=\"$(aarch64-linux-gnu-gcc --version | head -1)\"" "$stable/link6/guard-trial/kernel.config"
(cd "$work/initramfs"
 echo '52151e7f322f926b64049cdaa1410dc3ea6485525e0624b05813791c219ae933  busybox' | sha256sum -c -
 cp busybox "$out/")
git -c safe.directory="$repo/references/salami-camera-cphy" -C references/salami-camera-cphy \
    show "$ref:camss-csiphy-v212-cphy.h" > "$out/camss-csiphy-v212-cphy.h"
(cd "$out"; echo 'cf62c10a922ac4ed82363d7dc547f8f2baeba3b79d1513f436fb5d16f9d94d16  camss-csiphy-v212-cphy.h' | sha256sum -c -)
printf 'build=%s\nsalami-camera-cphy=%s\nproject=%s\n' "$(basename "$out")" "$ref" \
    "$(git -c safe.directory="$repo" rev-parse HEAD)" > "$out/SOURCES.txt"
# Only QEMU virt can enter the fixture.
(
    cd "$out/root"
    mkdir bin dev proc sys run
    cp ../busybox bin/
    ln -s busybox bin/sh
    install -m 755 "$repo/$lab/init.sh" init
    mknod dev/console c 5 1
    mknod dev/null c 1 3
    find . -print0 | sort -z | cpio -o -0 -H newc --quiet > ../qemu.cpio
)
if [[ $# == 4 ]]; then
    flags=()
    if [[ $4 != --ram ]]; then
        flags=(-DPHB110_SALAMI_MODE)
        echo 'mode=salami' >> "$out/SOURCES.txt"
        if [[ $4 != --ram-salami ]]; then echo 'rx=compare' >> "$out/SOURCES.txt"; fi
        if [[ $4 =~ ^--ram-(rdi|lite|rup|refill|stream|stop)$ ]]; then echo 'rdi=full' >> "$out/SOURCES.txt"; fi
        if [[ $4 =~ ^--ram-(rup|refill|stream|stop)$ ]]; then echo 'rup=after-rx' >> "$out/SOURCES.txt"; fi
        if [[ $4 == --ram-refill ]]; then echo 'refill=compare' >> "$out/SOURCES.txt"; fi
        if [[ $4 =~ ^--ram-(stream|stop)$ ]]; then echo 'stream=ack-first' >> "$out/SOURCES.txt"; fi
        if [[ $4 == --ram-stop ]]; then echo 'stop=quiesce' >> "$out/SOURCES.txt"; fi
        if [[ $4 == --ram-lite ]]; then
            flags+=(-DPHB110_LITE)
            echo 'path=lite' >> "$out/SOURCES.txt"
        fi
    fi
    (cd "$stable"; sha256sum --strict -c - <<'SUM'
8d6fac990f2d73766fd60f74fcd506ed9783f8c1752ed61fe19a8e07263ec48a  guard/tools/package-kernel.sh
37d84b3d162e0bc62e36c1f4e1c63c85ea0caa9f29be023eb2f8efe006ad948c  guard/tools/mkbootimg/mkbootimg.py
14dc8d6ec533f551ec05ffd9a986ced0fd1290a201f62c91dad329dd51dfe3ed  guard/tools/avb/avbtool.py
e3da7068e726c3eee23175477151b042c76bf7384db717bcbc96c0a94805aca1  link6/usb-gadget
SUM
    )
    root=$out/ram-root
    cp -a "$out/root" "$root"
    cp -a "$work/initramfs/extra/lib" "$root/"
    (cd "$root"; find lib -type f | sort | xargs sha256sum > ../firmware.sha256)
    (cd "$out"; echo '82c3acb99a8d19bebb10525c47e9a027d97a9c6886bf1fe7b5a416231e15c0e2  firmware.sha256' | sha256sum -c -)
    install -m 755 "$lab/ram-init.sh" "$root/init"
    install -m 755 "$stable/link6/usb-gadget" "$root/bin/"
    printf 'phb110-imx890-%s\n' "$(basename "$out")" > "$root/build-id"
    if [[ -n $perf ]]; then
        touch "$root/perf-test"
        echo 'perf=sg-dc' >> "$out/SOURCES.txt"
        if [[ $perf != perf ]]; then
            touch "$root/latency-test"
            echo 'latency=cpu0' >> "$out/SOURCES.txt"
        fi
        if [[ $perf == fast ]]; then
            touch "$root/fast-test"
            if [[ $cal == 1 ]]; then
                touch "$root/cal-test"
                touch "$root/vcm-test"
                touch "$root/qos-test"
                echo 'vcm=ak7377+dw9800s' >> "$out/SOURCES.txt"
                echo 'qos=driver' >> "$out/SOURCES.txt"
                echo 'cal=gain-vcm' >> "$out/SOURCES.txt"
            elif [[ $still == 1 ]]; then
                touch "$root/still-test"
                touch "$root/vcm-test"
                touch "$root/qos-test"
                echo 'vcm=ak7377+dw9800s' >> "$out/SOURCES.txt"
                echo 'qos=driver' >> "$out/SOURCES.txt"
                echo 'photo=single-raw10' >> "$out/SOURCES.txt"
            elif [[ $soak == 1 ]]; then
                touch "$root/soak-test"
                touch "$root/vcm-test"
                touch "$root/qos-test"
                echo 'vcm=ak7377+dw9800s' >> "$out/SOURCES.txt"
                echo 'qos=driver' >> "$out/SOURCES.txt"
                echo 'soak=3000-cci-vcm-irq' >> "$out/SOURCES.txt"
            else
                echo 'fast=300' >> "$out/SOURCES.txt"
            fi
        fi
    fi
    if [[ $4 =~ ^--ram-(stream|stop)$ ]]; then touch "$root/stream-test"; fi
    capture_src=$lab/capture.c
    if [[ $cal == 1 ]]; then capture_src=$lab/cal-vcm.c; fi
    if [[ $still == 1 ]]; then capture_src=tools/camera/still.c; fi
    aarch64-linux-gnu-gcc -Wall -Wextra -Werror -static -O2 -s "${flags[@]}" "$capture_src" -o "$root/bin/capture"
    if [[ -n $aux ]]; then
        echo "aux=$aux" >> "$out/SOURCES.txt"
        for name in $aux; do
            case "$name" in
                s5k3p9) type=FRONT; route='16 1 10' ;;
                imx581) type=WIDE; route='15 1 1a' ;;
                imx709) type=TELE; route='16 0 1a' ;;
            esac
            echo "$name $route" >> "$root/aux-test"
            aarch64-linux-gnu-gcc -Wall -Wextra -Werror -static -O2 -s "${flags[@]}" \
                "-DPHB110_AUX_$type" "$capture_src" -o "$root/bin/capture-$name"
        done
    fi
    aarch64-linux-gnu-gcc -static -O2 -s scripts/initramfs/reboot-fastboot.c -o "$root/bin/reboot-fastboot"
fi
unshare --mount --propagation private bash -euo pipefail -s -- \
    "$work" "$base" "$stable" "$out" "$obj" "$lab" <<'BUILD'
work=$1 base=$2 stable=$3 out=$4 obj=$5 lab=$6
repo=$PWD
src=$work/kernel
mount --bind "$out/view" "$work"
mount --bind "$out/tmp" /tmp
for name in kernel kernel-build; do
    mkdir "$out/$name-"{upper,work}
    lower="$stable/link6/$name-upper:$stable/usb/$name-upper:$stable/guard/image-$name-upper:$base/work/$name"
    mount -t overlay overlay -o "lowerdir=$lower,upperdir=$out/$name-upper,workdir=$out/$name-work" "$work/$name"
done
mkdir -p "$obj"
mount --move "$work/kernel-build" "$obj"
cp "$out/qemu.cpio" "$(dirname "$obj")/userdata.cpio"
[[ $(git -C "$src" rev-parse HEAD^{tree}) == 96b2b129a6d82954c843d89fb82fee214516cb0b ]]
echo "kernel=$(git -C "$src" rev-parse HEAD)" >> "$out/SOURCES.txt"
cmp "$stable/link6/guard-trial/kernel.config" "$obj/.config"
dts=$src/arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dts
cmp "$stable/link6/guard-trial/sm8550-oneplus-salami.dts" "$dts"
git -C "$src" diff --binary HEAD -- drivers/phy drivers/usb | cmp - "$stable/usb/usb-recovery.patch"
git -C "$src" diff --binary --abbrev=9 HEAD -- . ':!drivers/phy' ':!drivers/usb' \
    ':!arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dts' | cmp - "$stable/guard/kernel.patch"
sed -i '/oneplus,salami-voice-pair/d' "$dts"
echo '#define PHB110_IMX890_CPHY' >> "$dts"
if grep -Fxq mode=salami "$out/SOURCES.txt"; then echo '#define PHB110_SALAMI_MODE' >> "$dts"; fi
if [[ -f $out/ram-root/vcm-test ]]; then echo '#define PHB110_VCM' >> "$dts"; fi
cat config/salami-camera-trial.dtsi >> "$dts"
if [[ -f $out/ram-root/aux-test ]]; then
    while read -r name _; do echo "#define PHB110_${name^^}" >> "$dts"; done < "$out/ram-root/aux-test"
    cat config/salami-camera-aux.dtsi >> "$dts"
fi
camss=drivers/media/platform/qcom/camss
if [[ -f $out/ram-root/perf-test ]]; then
    git -C "$src" apply "$repo/patches/phb110-camera-perf.patch"
fi
git -C "$src" apply "$repo/patches/salami-imx890-power-up.patch"
git -C "$src" apply "$repo/patches/phb110-imx890-cphy.patch"
if grep -Fxq mode=salami "$out/SOURCES.txt"; then
    git -C "$src" apply "$repo/patches/phb110-imx890-salami-tables.patch"
    git -C "$src" apply "$repo/patches/phb110-imx890-salami-mode.patch"
    if grep -Fxq rx=compare "$out/SOURCES.txt"; then
        git -C "$src" apply "$repo/patches/phb110-imx890-rx.patch"
        if grep -Fxq rdi=full "$out/SOURCES.txt"; then
            git -C "$src" apply "$repo/patches/phb110-imx890-rdi.patch"
            if grep -Fxq rup=after-rx "$out/SOURCES.txt"; then
                git -C "$src" apply "$repo/patches/phb110-imx890-rup.patch"
                if grep -Fxq refill=compare "$out/SOURCES.txt"; then
                    git -C "$src" apply "$repo/patches/phb110-imx890-refill.patch"
                elif grep -Fxq stream=ack-first "$out/SOURCES.txt"; then
                    git -C "$src" apply "$repo/patches/phb110-imx890-stream.patch"
                    if grep -Fxq stop=quiesce "$out/SOURCES.txt"; then
                        git -C "$src" apply "$repo/patches/phb110-imx890-stop.patch"
                        if [[ -f $out/ram-root/aux-test ]]; then
                            git -C "$src" apply "$repo/patches/phb110-camera-aux.patch"
                        fi
                    fi
                fi
            fi
        fi
    fi
fi
if [[ -f $out/ram-root/qos-test ]]; then
    git -C "$src" apply "$repo/patches/phb110-camera-latency.patch"
    git -C "$src" apply "$repo/patches/phb110-camss-unwind.patch"
    git -C "$src" apply "$repo/patches/phb110-cci-fix.patch"
fi
export KBUILD_BUILD_USER=root KBUILD_BUILD_VERSION=4 KBUILD_BUILD_TIMESTAMP='Thu Dec 10 14:33:41 CST 2026'
KBUILD_BUILD_HOST=$(cat "$base/build-host")
export KBUILD_BUILD_HOST
args=(-s -C "$src" O="$obj" LOCALVERSION= -j"${JOBS:-6}")
"$src/scripts/config" --file "$obj/.config" -m VIDEO_IMX890
make "${args[@]}" olddefconfig
sed 's/^# CONFIG_VIDEO_IMX890 is not set$/CONFIG_VIDEO_IMX890=m/' "$stable/link6/guard-trial/kernel.config" | cmp - "$obj/.config"
printf '%s\n' 'init/utsversion-tmp.h: private KBUILD_BUILD_VERSION :=' \
    'init/utsversion-tmp.h: private KBUILD_BUILD_TIMESTAMP :=' > "$out/weak.mk"
MAKEFILES="$out/weak.mk" make "${args[@]}" Image
gzip -dc "$obj/usr/initramfs_inc_data" | cmp - "$out/qemu.cpio"
cmp "$obj/vmlinux.symvers" "$stable/link6/vmlinux.symvers"
cp "$obj/arch/arm64/boot/Image" "$out/"
cp "$obj/arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dtb" "$out/salami.dtb"
cp "$obj/.config" "$out/kernel.config"
cp "$obj/scripts/dtc/dtc" "$out/"
cp "$obj/System.map" "$out/"
modules=(drivers/i2c/busses/i2c-qcom-cci.ko drivers/media/mc/mc.ko
    drivers/media/v4l2-core/{videodev,v4l2-async,v4l2-fwnode,v4l2-cci}.ko
    drivers/media/i2c/imx890.ko drivers/media/common/videobuf2/videobuf2-{common,v4l2,memops,dma-sg}.ko
    )
if [[ -f $out/ram-root/perf-test ]]; then
    modules+=(drivers/media/common/videobuf2/videobuf2-dma-contig.ko)
fi
modules+=("$camss/qcom-camss.ko")
make "${args[@]}" "${modules[@]}"
loaded=,
for file in "${modules[@]}"; do
    m=$out/modules/$(basename "$file")
    aarch64-linux-gnu-strip --strip-debug -o "$m" "$obj/$file"
    deps=$(modinfo -F depends "$m" | tr ',-' ' _')
    for dep in $deps; do [[ $loaded == *",$dep,"* ]]; done
    name=$(modinfo -F name "$m")
    loaded+="$name,"
    echo "$(basename "$m") $name" >> "$out/modules/order"
done
cp "$lab/id-adapter.c" "$lab/receiver.c" "$out/fixture/"
# Compile the same RX helpers against a RAM register bank. Omit other
# CSID functions as they need the rest of CAMSS and a platform device.
sed -n '1,/^static void __csid_configure_rx(/p' "$src/$camss/camss-csid-gen3.c" > "$out/fixture/rx.inc"
sed -n '/^static void __csid_configure_rx(/,/^}/p' "$src/$camss/camss-csid-gen3.c" | tail -n +2 >> "$out/fixture/rx.inc"
if grep -Fxq rdi=full "$out/SOURCES.txt"; then
    (
        echo '#define PHB110_TEST_RDI'
        echo '#define csid_is_lite(dev) ((dev)->res->is_lite)'
        if grep -Fxq rup=after-rx "$out/SOURCES.txt"; then
            sed -n '/^static void csid_subdev_reg_update(.*clear)$/,/^}/p' "$src/$camss/camss-csid-gen3.c"
        fi
        sed -n '/^const struct csid_format_info \*csid_get_fmt_entry(/,/^}/p' "$src/$camss/camss-csid.c"
        sed -n '/^static void __csid_ctrl_rdi(/,/^static void csid_configure_stream(/p' \
            "$src/$camss/camss-csid-gen3.c"
        sed -n '/^static void csid_configure_stream(/,/^}/p' "$src/$camss/camss-csid-gen3.c" | tail -n +2
        if grep -Fxq rup=after-rx "$out/SOURCES.txt"; then
            # Exercise the same buffer queue, register writes and IRQ handler in QEMU.
            echo '#define vfe_is_lite(dev) ((dev)->res->is_lite)'
            echo '#define camss_find_sensor_pad(entity) NULL'
            echo '#define vb2_buffer_done(buffer, state) record_done(buffer, state)'
            sed -n '/^void camss_reg_update(/,/^}/p; /^void camss_buf_done(/,/^}/p' "$src/$camss/camss.c"
            sed -n '/^static irqreturn_t csid_isr(/,/^}/p' "$src/$camss/camss-csid-gen3.c"
            sed -n '/^#define IS_VFE_690(/,/^}/p; /^static void vfe_wm_update(/,/^}/p;
                /^static void vfe_reg_update(/,/^}/p; /^static inline void vfe_reg_update_clear(/,/^}/p' \
                "$src/$camss/camss-vfe-gen3.c"
            sed -n '/^struct camss_buffer \*vfe_buf_get_pending(/,/^}/p; /^void vfe_buf_done(/,/^}/p;
                /^int vfe_enable_output_v2(/,/^}/p' "$src/$camss/camss-vfe.c"
            if grep -Fxq stop=quiesce "$out/SOURCES.txt"; then
                echo '#define synchronize_irq(irq) record_drain()'
                sed -n '/^static void phb110_quiesce_rdi0(/,/^}/p' "$src/$camss/camss-vfe.c"
                echo '#undef synchronize_irq'
            fi
        fi
    ) >> "$out/fixture/rx.inc"
fi
sed -n '/^#define LANE_CFG_BITWIDTH/p; /^static u32 csid_get_lane_assign(/,/^}/p' \
    "$src/$camss/camss-csid.c" >> "$out/fixture/rx.inc"
printf 'obj-m := id-adapter.o receiver.o\nccflags-y := -I%s/%s\n' "$src" "$camss" > "$out/fixture/Makefile"
if [[ -f $out/ram-root/perf-test ]]; then
    sed -n '/^static int video_queue_setup(/,/^}/p; /^static int video_buf_init(/,/^}/p' \
        "$src/$camss/camss-video.c" > "$out/fixture/allocator.inc"
    echo 'ccflags-y += -DPHB110_TEST_PERF' >> "$out/fixture/Makefile"
fi
if grep -Fxq mode=salami "$out/SOURCES.txt"; then echo 'ccflags-y += -DPHB110_SALAMI_MODE' >> "$out/fixture/Makefile"; fi
if grep -Fxq rup=after-rx "$out/SOURCES.txt"; then echo 'ccflags-y += -DPHB110_TEST_RUP' >> "$out/fixture/Makefile"; fi
if grep -Fxq refill=compare "$out/SOURCES.txt"; then echo 'ccflags-y += -DPHB110_TEST_REFILL' >> "$out/fixture/Makefile"; fi
if grep -Fxq stream=ack-first "$out/SOURCES.txt"; then echo 'ccflags-y += -DPHB110_TEST_STREAM' >> "$out/fixture/Makefile"; fi
if grep -Fxq stop=quiesce "$out/SOURCES.txt"; then echo 'ccflags-y += -DPHB110_TEST_STOP' >> "$out/fixture/Makefile"; fi
if [[ -f $out/ram-root/aux-test ]]; then
    python3 drivers/camera/phb110-aux/modes.py "${SALAMI_CAMERA_ODM_DIR:-${PHB110_AUX_ODM:-build/camera-20261215/stock}}" \
        "$src" "$out/fixture/phb110-modes.h" | tee -a "$out/SOURCES.txt"
    cp drivers/camera/phb110-aux/phb110-aux.c "$out/fixture/"
    echo 'obj-m += phb110-aux.o' >> "$out/fixture/Makefile"
    echo 'ccflags-y += -DPHB110_TEST_AUX' >> "$out/fixture/Makefile"
fi
if [[ -f $out/ram-root/vcm-test ]]; then
    cp drivers/camera/phb110-vcm/phb110-vcm.c "$out/fixture/"
    echo 'obj-m += phb110-vcm.o' >> "$out/fixture/Makefile"
fi
make "${args[@]}" M="$out/fixture" modules
if [[ -f $out/ram-root/aux-test ]]; then
    aarch64-linux-gnu-strip --strip-debug -o "$out/modules/phb110-aux.ko" "$out/fixture/phb110-aux.ko"
    # CAMSS holds references to the registered sensor subdevices. Load
    # the bridge last so reverse teardown releases those references first.
    sed -i '/^qcom-camss\.ko /i phb110-aux.ko phb110_aux' "$out/modules/order"
    grep -qx 'phb110-aux.ko phb110_aux' "$out/modules/order"
    if [[ ! -f $out/ram-root/perf-test ]]; then echo 'aux_cycles=2' >> "$out/SOURCES.txt"; fi
    echo 'aux_cci=stream' >> "$out/SOURCES.txt"
fi
if [[ -f $out/ram-root/vcm-test ]]; then
    aarch64-linux-gnu-strip --strip-debug -o "$out/modules/phb110-vcm.ko" "$out/fixture/phb110-vcm.ko"
    sed -i '/^qcom-camss\.ko /i phb110-vcm.ko phb110_vcm' "$out/modules/order"
    grep -qx 'phb110-vcm.ko phb110_vcm' "$out/modules/order"
fi
for file in id-adapter receiver; do
    aarch64-linux-gnu-strip --strip-debug -o "$out/modules/$file.ko" "$out/fixture/$file.ko"
done
python3 "$lab/verify.py" "$out"
if [[ -d $out/ram-root ]]; then
    root=$out/ram-root
    mkdir "$root/modules"
    cp "$out/modules/order" "$root/modules/"
    while read -r file name; do
        cp "$out/modules/$file" "$root/modules/"
    done < "$out/modules/order"
    (cd "$root"; find . -print0 | sort -z | cpio -o -0 -H newc --quiet > ../ram.cpio)
    cp "$out/ram.cpio" "$(dirname "$obj")/userdata.cpio"
    MAKEFILES="$out/weak.mk" make "${args[@]}" Image
    gzip -dc "$obj/usr/initramfs_inc_data" | cmp - "$out/ram.cpio"
    cmp "$obj/vmlinux.symvers" "$stable/link6/vmlinux.symvers"
    cmp "$obj/.config" "$out/kernel.config"
    cmp "$obj/arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dtb" "$out/salami.dtb"
    mkdir "$out/ram"
    cp "$obj/arch/arm64/boot/Image" "$obj/System.map" "$out/salami.dtb" "$out/ram/"
    cp "$out/SOURCES.txt" "$out/ram/"
    python3 "$lab/verify.py" "$out/ram"
    cat "$out/ram/Image" "$out/salami.dtb" > "$obj/Image-dtb"
    export MKBOOTIMG=$stable/guard/tools/mkbootimg/mkbootimg.py AVBTOOL=$stable/guard/tools/avb/avbtool.py
    SALAMI_BOOT_ONLY=1 sh "$stable/guard/tools/package-kernel.sh" "$src" "$obj" "$out/ram" camera
    cmp "$obj/Image-dtb" "$out/ram/Image"
    [[ $(stat -c %s "$out/ram/boot.img") == 201326592 ]]
    cmp -n "$(stat -c %s "$out/ram/Image")" "$out/ram/boot.img" "$out/ram/Image" 4096 0
    git -C "$src" diff --binary HEAD > "$out/ram/kernel-changes.patch"
    sha256sum "$out/ram/boot.img"
fi
BUILD
sha256sum --strict --quiet -c "$out/inputs.sha256"
(cd "$out"; sha256sum Image kernel.config salami.dtb System.map qemu.cpio modules/* \
    dtc camss-csiphy-v212-cphy.h SOURCES.txt inputs.sha256 > SHA256SUMS
 if [[ -d ram ]]; then
    sha256sum ram.cpio firmware.sha256 ram/{Image,System.map,salami.dtb,boot.img,kernel.config,kernel-changes.patch,evidence/avb.txt} >> SHA256SUMS
 fi
 sha256sum --strict --quiet -c SHA256SUMS)
echo "PHB110 offline camera build passed"
