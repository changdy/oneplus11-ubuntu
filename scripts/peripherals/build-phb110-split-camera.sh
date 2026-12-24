#!/usr/bin/env bash
# Build persistent built-in PHB110 split-cam* boot image on top of split1:
# writable userdata, IRQ split (apps_rsc->CPU1, ufshcd->CPU2), all 4 cameras + 3 VCMs
# with CCI switch-reset & camss unwind fixes. NO return timer, NO overlay, NO watchdog.
set -euo pipefail
umask 077

if [[ $EUID != 0 || $# != 8 ]]; then
    echo "Usage: $0 BASE GUARD USB VOICE_INPUTS VOICE_DEBS FULL_MODS SPLIT1_DIR ODM_DIR" >&2
    exit 2
fi

repo=$(cd "$(dirname "$0")/../.." && pwd)
base=$(realpath -e "$1")
guard=$(realpath -e "$2")
usb=$(realpath -e "$3")
voice=$(realpath -e "$4")
archive=$(realpath -e "$5")
full=$(realpath -e "$6")
split1=$(realpath -e "$7")
odm=$(realpath -e "$8")
out=$(realpath -m "${OUT_DIR:?set OUT_DIR to a new output directory}")
work=/opt/salami-build/phosh-hardened-mdss-icc-modclk-20261210/work
release=7.3.5-salami-phosh-adsp-rpmh-trial

for p in "$repo" "$base" "$guard" "$usb" "$voice" "$archive" "$full" "$split1" "$odm" "$out"; do
    [[ $p != "$work"* && $p != /tmp/* && $p != *[,:[:space:]]* ]]
done
for p in "$base" "$guard" "$usb" "$voice" "$archive" "$full" "$split1" "$odm"; do
    [[ $out != "$p"* ]]
done

cd "$repo"
export LC_ALL=C TZ=Asia/Shanghai PYTHONDONTWRITEBYTECODE=1 SOURCE_DATE_EPOCH=1797292800
export ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-

(cd "$guard"; sha256sum --strict --quiet -c SHA256SUMS)
(cd "$usb"; sha256sum --strict --quiet -c SHA256SUMS)
(cd "$voice"; sha256sum --strict --quiet -c SHA256SUMS)
(cd "$archive"; sha256sum --strict --quiet -c SHA256SUMS)
(cd "$full"; sha256sum --strict --quiet -c SHA256SUMS tree.sha256)
(cd "$split1"; sha256sum --strict --quiet -c SHA256SUMS)
grep -Fxq "CONFIG_CC_VERSION_TEXT=\"$(aarch64-linux-gnu-gcc --version | sed -n '1p')\"" "$usb/guard-trial/kernel.config"

rm -rf "$out"
mkdir -p "$out"/{tmp,view/{kernel,kernel-build,initramfs},modules,aux-build,vcm-build,cam-check,full-guard}
cp "$full/modules/"*.ko "$out/modules/"
cp "$usb/usb-gadget" "$out/"

cat > "$out/cam-check/SOURCES.txt" <<'SRC'
mode=salami
aux=s5k3p9 imx581 imx709
vcm=ak7377+dw9800s
SRC

camera_patches=(
    phb110-camera-perf salami-imx890-power-up phb110-imx890-cphy
    phb110-imx890-salami-tables phb110-imx890-salami-mode phb110-imx890-rx
    phb110-imx890-rdi phb110-imx890-rup phb110-imx890-stream phb110-imx890-stop
    phb110-camera-aux phb110-camera-latency phb110-camss-unwind phb110-cci-fix
)

# 1. Build camera kernel modules against split1's m1 exact vmlinux ABI and merge into modroot.
unshare --mount --propagation private bash -euo pipefail -s -- \
    "$repo" "$work" "$base" "$guard" "$full" "$odm" "$out" "$release" "${camera_patches[@]}" <<'MODBUILD'
repo=$1 work=$2 base=$3 guard=$4 full=$5 odm=$6 out=$7 release=$8
shift 8
patches=("$@")
mount --bind "$out/view" "$work"
mount --bind "$base/work/initramfs" "$work/initramfs"
mount -o remount,bind,ro "$work/initramfs"
mount --bind "$out/tmp" /tmp
for name in kernel kernel-build; do
    mkdir "$out/mod-$name-"{upper,work}
    mount -t overlay overlay \
        -o "lowerdir=$full/$name-upper:$guard/modules-$name-upper:$base/work/$name,upperdir=$out/mod-$name-upper,workdir=$out/mod-$name-work" \
        "$work/$name"
done
src=$work/kernel obj=$work/kernel-build
cmp "$full/kernel.config" "$obj/.config"
cmp "$full/Module.symvers" "$obj/Module.symvers"
for patch in "${patches[@]}"; do
    git -C "$src" apply "$repo/patches/$patch.patch"
done
"$src/scripts/config" --file "$obj/.config" -m VIDEO_IMX890
make -s -C "$src" O="$obj" LOCALVERSION= olddefconfig
sed 's/^# CONFIG_VIDEO_IMX890 is not set$/CONFIG_VIDEO_IMX890=m/' "$full/kernel.config" | cmp - "$obj/.config"
cp "$obj/.config" "$out/mod-kernel.config"
export KBUILD_BUILD_USER=root
KBUILD_BUILD_HOST=$(cat "$base/build-host")
export KBUILD_BUILD_HOST
mods=(
    drivers/i2c/busses/i2c-qcom-cci.ko
    drivers/media/mc/mc.ko
    drivers/media/v4l2-core/videodev.ko
    drivers/media/v4l2-core/v4l2-async.ko
    drivers/media/v4l2-core/v4l2-fwnode.ko
    drivers/media/v4l2-core/v4l2-cci.ko
    drivers/media/i2c/imx890.ko
    drivers/media/common/videobuf2/videobuf2-common.ko
    drivers/media/common/videobuf2/videobuf2-v4l2.ko
    drivers/media/common/videobuf2/videobuf2-memops.ko
    drivers/media/common/videobuf2/videobuf2-dma-sg.ko
    drivers/media/common/videobuf2/videobuf2-dma-contig.ko
    drivers/media/platform/qcom/camss/qcom-camss.ko
)
make -s -C "$src" O="$obj" LOCALVERSION= -j"${JOBS:-8}" "${mods[@]}"
cp "$full/Module.symvers" "$obj/Module.symvers"
cp "$repo/drivers/camera/phb110-aux/"{Kbuild,phb110-aux.c} "$out/aux-build/"
python3 "$repo/drivers/camera/phb110-aux/modes.py" "$odm" "$src" "$out/aux-build/phb110-modes.h"
make -s -C "$src" O="$obj" LOCALVERSION= -j"${JOBS:-8}" M="$out/aux-build" modules
cp "$repo/drivers/camera/phb110-vcm/"{Kbuild,phb110-vcm.c} "$out/vcm-build/"
make -s -C "$src" O="$obj" LOCALVERSION= -j"${JOBS:-8}" M="$out/vcm-build" modules

cp -a "$full/root" "$out/modroot"
mroot=$out/modroot/lib/modules/$release
install -d "$mroot/kernel/drivers/media/i2c" "$mroot/extra"
aarch64-linux-gnu-strip --strip-debug -o "$mroot/kernel/drivers/i2c/busses/i2c-qcom-cci.ko" "$obj/drivers/i2c/busses/i2c-qcom-cci.ko"
aarch64-linux-gnu-strip --strip-debug -o "$mroot/kernel/drivers/media/i2c/imx890.ko" "$obj/drivers/media/i2c/imx890.ko"
aarch64-linux-gnu-strip --strip-debug -o "$mroot/kernel/drivers/media/platform/qcom/camss/qcom-camss.ko" "$obj/drivers/media/platform/qcom/camss/qcom-camss.ko"
aarch64-linux-gnu-strip --strip-debug -o "$mroot/extra/phb110-aux.ko" "$out/aux-build/phb110-aux.ko"
aarch64-linux-gnu-strip --strip-debug -o "$mroot/extra/phb110-vcm.ko" "$out/vcm-build/phb110-vcm.ko"
test -s "$mroot/kernel/drivers/dma-buf/heaps/system_heap.ko"
test -s "$mroot/kernel/drivers/dma-buf/heaps/cma_heap.ko"
depmod -b "$out/modroot" -e -F "$obj/System.map" "$release" 2> "$out/depmod.log"
test ! -s "$out/depmod.log"
cp "$obj/System.map" "$out/mod-System.map"
MODBUILD

# 2. Assemble persistent writable-userdata initramfs (exact split1 flow + camera full-modules.tar).
# NO server.tar, NO overlay.ko, NO salami-trial-reset.ko, NO return timer.
python3 - "$repo" "$base" "$usb" "$voice" "$archive" "$full" "$out" "$release" <<'PY'
import io, runpy, sys, tarfile
from pathlib import Path

repo, base, usb, voice_dir, archive, full, out = map(Path, sys.argv[1:8])
release = sys.argv[8]
scripts = repo / "scripts"
voice = runpy.run_path(str(scripts / "peripherals/phb110-voice-pair.py"))
mm = runpy.run_path(str(scripts / "prepare-salami-mm-boot.py"))
lab = runpy.run_path(str(scripts / "prepare-phb110-lab.py"))
cpio = runpy.run_path(str(scripts / "phb110-initramfs.py"))
once, sha, check = mm["once"], mm["sha"], voice["check"]

root = out / "modroot/lib/modules" / release
msm = lab["PAIRS"]["F"][0]
iris = mm["IRIS"]
check(root / "kernel/drivers/gpu/drm/msm/msm.ko", msm)
check(root / "kernel/drivers/media/platform/qcom/iris/qcom-iris.ko", iris)
for line in (voice_dir / "base/package/usr/lib/salami/voice/stock.sha256").read_text().splitlines():
    digest, name = line.split()
    prefix = f"usr/lib/modules/{release}/"
    if name.startswith(prefix):
        check(root / name.removeprefix(prefix), digest)

data = {"modules/" + name: body for name, body in voice["files"](root).items()}
data["module.sha256"] = voice["manifest"](data)
buf = io.BytesIO()
with tarfile.open(fileobj=buf, mode="w", format=tarfile.GNU_FORMAT) as tar:
    for name, body in sorted(data.items()):
        m = tarfile.TarInfo(name)
        m.mode = 0o644
        m.size = len(body)
        tar.addfile(m, io.BytesIO(body))
payload = buf.getvalue()
(out / "full-modules.tar").write_bytes(payload)

config = usb / "guard-trial/kernel.config"
v3 = repo / "config/phb110-iris-v3"
script = mm["render_pair"](v3, out / "modules", config, msm).decode()
hook = (scripts / "initramfs/full-modules.sh.in").read_text()
hook = once(hook, "__ARCHIVE__", sha(payload))
hook = once(hook, "__INDEX__", sha((root / "modules.dep.bin").read_bytes()))
script = once(script, "mm_originals && mm_prepare ||", hook + "mm_originals && mm_prepare && full_prepare ||")
script = once(script, "if mm_originals &&", "if mm_originals && full_bind &&")

anchor = "umount /newroot\nenable_userdata\n"
script = once(script, anchor, '''if [ "$board" = salami ]; then
    if /bin/sh /bin/phb110-irq split >> /run/evidence/report.txt 2>&1; then
        report "IRQ trial split verified"
    else
        report "IRQ trial split skipped or failed, check report"
    fi
fi
''' + anchor)

voice["need"]("enable_userdata" in script and "salami-trial-reset" not in script and "server.tar" not in script,
              "persistent split-cam handoff check failed")

extra = [
    (b"etc/full-modules.tar", payload),
    (b"bin/phb110-irq", (scripts / "initramfs/phb110-irq.sh").read_bytes()),
]
staging = out / "full-guard"
(staging / "guard-handoff").write_bytes(script.encode())
cpio_data = cpio["compose"]((base / "stock.cpio").read_bytes(), out / "modules",
                            script.encode(), gadget=(usb / "usb-gadget").read_bytes())
(staging / "guard.cpio").write_bytes(cpio_data)
import subprocess
vroot = out / "voice-root"
for part in ("modules", "format", *voice["PACKAGES"]):
    manifest = voice_dir / part / "inputs.sha256"
    if not manifest.is_file():
        continue
    for line in manifest.read_text().splitlines():
        want, rel = line.split()
        dst = vroot / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        src_path = repo / rel
        if sha(src_path.read_bytes()) == want:
            if not dst.exists():
                dst.symlink_to(src_path)
        else:
            body = subprocess.check_output(["git", "-C", str(repo), "show", f"bd80720:{rel}"])
            voice["need"](sha(body) == want, f"voice input mismatch at bd80720: {rel}")
            dst.write_bytes(body)
for extra_rel in ("scripts/phb110-initramfs.py", "scripts/initramfs/usb-voice-stage.sh"):
    dst = vroot / extra_rel
    dst.parent.mkdir(parents=True, exist_ok=True)
    if not dst.exists():
        dst.symlink_to(repo / extra_rel)
voice["install_inputs"].__globals__["ROOT"] = vroot
voice["stage"](staging, voice_dir, archive, out, extra_files=extra, require_voice=True)
PY

# 3. Build matching Image + embedded DTB (layered on split1, appending all 4 cameras + 3 VCMs).
unshare --mount --propagation private bash -euo pipefail -s -- \
    "$repo" "$work" "$base" "$guard" "$usb" "$full" "$split1" "$out" <<'IMG'
repo=$1 work=$2 base=$3 guard=$4 usb=$5 full=$6 split1=$7 out=$8
py=$repo/scripts/peripherals/phb110-voice-pair.py
mount --bind "$out/view" "$work"
mount --bind "$base/work/initramfs" "$work/initramfs"
mount -o remount,bind,ro "$work/initramfs"
mount --bind "$out/tmp" /tmp
for name in kernel kernel-build; do
    mkdir "$out/img-$name-"{upper,work}
    mount -t overlay overlay \
        -o "lowerdir=$split1/$name-upper:$usb/$name-upper:$guard/image-$name-upper:$base/work/$name,upperdir=$out/img-$name-upper,workdir=$out/img-$name-work" \
        "$work/$name"
done
src=$work/kernel
obj=/tmp/salami-userdata-boot.CFPRLg/obj
mkdir -p "$obj"
mount --move "$work/kernel-build" "$obj"
install -m 0400 "$out/guard.cpio" "${obj%/*}/userdata.cpio"
grep -Fq 'oneplus,salami-voice-pair' "$src/arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dts"
{
    printf '\n#define PHB110_IMX890_CPHY\n#define PHB110_SALAMI_MODE\n#define PHB110_VCM\n'
    cat "$repo/config/salami-camera-trial.dtsi"
    printf '\n#define PHB110_S5K3P9\n#define PHB110_IMX581\n#define PHB110_IMX709\n'
    cat "$repo/config/salami-camera-aux.dtsi"
} >> "$src/arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dts"

config() { sed -E '/^CONFIG_(CMDLINE|INITRAMFS_SOURCE)=/d' "$1"; }
diff -u <(config "$full/kernel.config") <(config "$obj/.config")
export KBUILD_BUILD_USER=root KBUILD_BUILD_VERSION=4 KBUILD_BUILD_TIMESTAMP='Thu Dec 10 14:33:41 CST 2026'
KBUILD_BUILD_HOST=$(cat "$base/build-host")
export KBUILD_BUILD_HOST
printf '%s\n' 'init/utsversion-tmp.h: private KBUILD_BUILD_VERSION :=' \
    'init/utsversion-tmp.h: private KBUILD_BUILD_TIMESTAMP :=' > "$out/weak.mk"
MAKEFILES="$out/weak.mk" make -s -C "$src" O="$obj" LOCALVERSION= -j"${JOBS:-8}" Image
gzip -dc "$obj/usr/initramfs_inc_data" | cmp - "$out/guard.cpio"
awk '$3=="vmlinux"' "$full/Module.symvers" | cmp - "$obj/vmlinux.symvers"
cp "$obj/arch/arm64/boot/Image" "$out/cam-check/Image"
cp "$obj/System.map" "$out/cam-check/System.map"
cp "$obj/arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dtb" "$out/cam-check/salami.dtb"
cp "$obj/arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dtb" "$out/salami.dtb"
python3 "$repo/scripts/probes/imx890/verify.py" "$out/cam-check"
cp "$obj/vmlinux.symvers" "$out/"
cp "$obj/.config" "$out/guard-trial-kernel.config"
aarch64-linux-gnu-objcopy --dump-section .notes="$out/kernel.notes" "$obj/vmlinux" "$out/tmp/vmlinux-copy"
python3 "$py" pair "$out" combined "$out/kernel.notes"
python3 - "$obj" "$out" <<'FINISH'
import runpy, sys
from pathlib import Path
obj, out = map(Path, sys.argv[1:3])
py = runpy.run_path("scripts/peripherals/phb110-voice-pair.py")
pair = (out / "combined/pair").read_text().strip()
assert pair == py["sha"]((out / "kernel.notes").read_bytes()) + " " + py["sha"]((out / "combined/runtime.sha256").read_bytes())
arm = obj / "arch/arm64/boot"
template = arm / "dts/qcom/sm8550-oneplus-salami.dtb"
tree = template.read_bytes()
marker = py["RESERVED"].encode() + b"\0"
assert tree.count(marker) == 1
image = (arm / "Image").read_bytes()
symbols = obj / "System.map"
start, end = py["builtin"](image, symbols, tree)
filled = tree.replace(marker, pair.encode() + b"\0")
assert len(tree) == len(filled)
(out / "salami.dtb").write_bytes(filled)
packed = image[:start] + filled + image[end:]
py["builtin"](packed, symbols, filled)
(obj / "Image-dtb").write_bytes(packed + filled)
print("Verified linked built-in and appended split-cam Salami DTBs", start, end)
FINISH
export MKBOOTIMG=$guard/tools/mkbootimg/mkbootimg.py AVBTOOL=$guard/tools/avb/avbtool.py
SALAMI_BOOT_ONLY=1 sh "$guard/tools/package-kernel.sh" "$src" "$obj" "$out/guard-trial" split-cam
grep -Fq 'boot: Successfully verified' "$out/guard-trial/evidence/avb.txt"
[[ $(stat -c %s "$out/guard-trial/boot.img") == 201326592 ]]
IMG

(cd "$out"
 sha256sum full-modules.tar guard.cpio guard-handoff salami.dtb kernel.notes \
    combined/pair combined/runtime.sha256 \
    guard-trial/{boot.img,kernel.config,Image,evidence/avb.txt} > SHA256SUMS
 sha256sum --strict --quiet -c SHA256SUMS
 grep -E 'boot\.img$' SHA256SUMS)
echo "PHB110 persistent split-cam image built cleanly (writable userdata, NO trial timer)."
