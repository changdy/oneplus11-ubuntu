#!/usr/bin/env bash
# Build an ephemeral, read-only-UFS full-Ubuntu PHB110 boot image integrating
# all four cameras, three rear VCMs, libcamera-ipa (0.7 SoftISP), PipeWire
# libcamera SPA plugin, and /usr/bin/cam in a volatile RAM overlay.
# Never flashes or connects to the phone.
set -euo pipefail
umask 077

if [[ $EUID != 0 || $# != 10 ]]; then
    echo "Usage: $0 BASE GUARD USB VOICE_INPUTS VOICE_DEBS FULL_MODS EXTRAS ODM_DIR DEBS_DIR NEW_OUTPUT" >&2
    exit 2
fi

repo=$(cd "$(dirname "$0")/../.." && pwd)
base=$(realpath -e "$1")
guard=$(realpath -e "$2")
usb=$(realpath -e "$3")
voice=$(realpath -e "$4")
archive=$(realpath -e "$5")
full=$(realpath -e "$6")
extras=$(realpath -e "$7")
odm=$(realpath -e "$8")
debs=$(realpath -e "$9")
out=$(realpath -m "${10}")
k1=$(realpath -e "${K1_DIR:-/opt/salami-build/split-server-20261216-01/k1}")
work=/opt/salami-build/phosh-hardened-mdss-icc-modclk-20261210/work
release=7.3.5-salami-phosh-adsp-rpmh-trial

for p in "$repo" "$base" "$guard" "$usb" "$voice" "$archive" "$full" "$extras" "$odm" "$debs" "$k1" "$out"; do
    [[ $p != "$work"* && $p != /tmp/* && $p != *[,:[:space:]]* ]]
done
for p in "$base" "$guard" "$usb" "$voice" "$archive" "$full" "$extras" "$odm" "$debs" "$k1"; do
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
(cd "$extras"; sha256sum --strict --quiet -c SHA256SUMS)
(cd "$k1"; sha256sum --strict --quiet -c SHA256SUMS)
grep -Fxq "CONFIG_CC_VERSION_TEXT=\"$(aarch64-linux-gnu-gcc --version | sed -n '1p')\"" "$usb/guard-trial/kernel.config"

mkdir -p "$out"/{tmp,view/{kernel,kernel-build,initramfs},modules,aux-build,vcm-build,overlay,cam-check,full-guard}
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

# 1. Build camera kernel modules against m1's exact vmlinux ABI and merge into modroot.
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
depmod -b "$out/modroot" -e -F "$obj/System.map" "$release" 2> "$out/depmod.log"
test ! -s "$out/depmod.log"
cp "$obj/System.map" "$out/mod-System.map"
MODBUILD

# 2. Build ephemeral RAM overlay (camera.tar) with libcamera-ipa, SPA plugin, /usr/bin/cam, rules, and 7-min return timer.
ov=$out/overlay
units=$ov/etc/systemd/system
(
umask 022
mkdir -p "$units/timers.target.wants" "$units/docker.service.d" "$units/containerd.service.d" \
    "$ov/etc/udev/rules.d" "$ov/etc/modprobe.d" "$ov/etc/modules-load.d"
dpkg-deb -x "$debs/libcamera-ipa_0.7.0-1ubuntu2_arm64.deb" "$ov"
dpkg-deb -x "$debs/libspa-0.2-libcamera_1.6.2-1ubuntu1.3_arm64.deb" "$ov"
dpkg-deb -x "$debs/libevent-2.1-7t64_2.1.13-stable-1build1_arm64.deb" "$ov"
dpkg-deb -x "$debs/libevent-pthreads-2.1-7t64_2.1.13-stable-1build1_arm64.deb" "$ov"
mkdir -p "$out/tools-extract"
dpkg-deb -x "$debs/libcamera-tools_0.7.0-1ubuntu2_arm64.deb" "$out/tools-extract"
install -d "$ov/usr/bin"
install -m 0755 "$out/tools-extract/usr/bin/cam" "$ov/usr/bin/cam"
install -m 0755 "$out/tools-extract/usr/bin/libcamerify" "$ov/usr/bin/libcamerify"

printf '{}\n' > "$ov/etc/salami-server-docker.json"
cat > "$units/docker.service.d/99-salami-server.conf" <<'EOF'
[Unit]
ConditionPathExists=/run/salami-server-trial/boot-id
[Service]
ExecStart=
ExecStart=/usr/bin/dockerd -H fd:// --containerd=/run/containerd/containerd.sock --config-file=/etc/salami-server-docker.json --data-root=/run/salami-server/docker
EOF
cat > "$units/containerd.service.d/99-salami-server.conf" <<'EOF'
[Unit]
ConditionPathExists=/run/salami-server-trial/boot-id
[Service]
ExecStart=
ExecStart=/usr/bin/containerd --root /run/salami-server/containerd
EOF

cat > "$ov/etc/modprobe.d/salami-camera.conf" <<'EOF'
options qcom_camss salami_contig=1 salami_latency_us=1000
blacklist i2c_qcom_cci
blacklist imx890
blacklist phb110_aux
blacklist phb110_vcm
blacklist qcom_camss
EOF
cat > "$ov/etc/udev/rules.d/60-salami-ufs-read-only.rules" <<'EOF'
ACTION=="add", SUBSYSTEM=="block", KERNELS=="1d84000.ufshc", ATTR{ro}=="0", RUN+="/usr/sbin/blockdev --setro %N"
EOF
cat > "$ov/etc/udev/rules.d/65-salami-camera-perms.rules" <<'EOF'
SUBSYSTEM=="media", GROUP="video", MODE="0660", TAG+="uaccess"
SUBSYSTEM=="video4linux", GROUP="video", MODE="0660", TAG+="uaccess"
SUBSYSTEM=="dma_heap", GROUP="video", MODE="0660", TAG+="uaccess"
SUBSYSTEM=="dma_heap", KERNEL=="system", SYMLINK+="dma_heap/linux,cma"
EOF
cat > "$units/salami-camera-bringup.service" <<'UNIT'
[Unit]
Description=Load PHB110 camera stack after boot completes
After=multi-user.target ssh.service greetd.service
ConditionPathExists=/run/salami-server-trial/boot-id

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/bin/sh -c 'for m in system_heap cma_heap i2c-qcom-cci imx890 phb110-aux phb110-vcm qcom-camss; do /usr/sbin/modprobe "$m" || exit 1; done; ln -sf system /dev/dma_heap/linux,cma; /usr/bin/udevadm trigger --subsystem-match=media --subsystem-match=video4linux --subsystem-match=dma_heap; /usr/bin/udevadm settle --timeout=5 || true'

[Install]
WantedBy=multi-user.target
UNIT
mkdir -p "$units/multi-user.target.wants" "$ov/etc/systemd/user/wireplumber.service.d"
cat > "$ov/etc/systemd/user/wireplumber.service.d/99-salami-camera.conf" <<'EOF'
[Service]
Environment=LIBCAMERA_SOFTISP_MODE=cpu
EOF
ln -s ../salami-camera-bringup.service "$units/multi-user.target.wants/"
cat > "$units/salami-rpmh-trial-return.service" <<'UNIT'
[Unit]
Description=Reboot from the read-only PHB110 camera trial
ConditionPathExists=/run/salami-server-trial/boot-id

[Service]
Type=oneshot
ExecStart=/usr/bin/systemctl --no-block reboot
UNIT
cat > "$units/salami-rpmh-trial-return.timer" <<'UNIT'
[Unit]
Description=Return to the installed boot after seven minutes
ConditionPathExists=/run/salami-server-trial/boot-id

[Timer]
OnBootSec=420s
AccuracySec=1s
UNIT
ln -s ../salami-rpmh-trial-return.timer "$units/timers.target.wants/"

chmod 0755 "$ov"
find "$ov/etc" -type d -exec chmod 0755 {} +
find "$ov/etc" -type f -exec chmod 0644 {} +
[[ $(stat -c %a "$ov") == 755 && $(stat -c %a "$ov/etc") == 755 && $(stat -c %a "$ov/usr") == 755 ]]
[[ $(stat -c %a "$ov/etc/udev/rules.d/65-salami-camera-perms.rules") == 644 ]]
)

tar --sort=name --format=gnu --owner=0 --group=0 --mtime=@0 -C "$ov" -cf "$out/camera.tar" .

# 3. Assemble full-modules.tar + read-only-UFS initramfs (identical safety model to k1).
python3 - "$repo" "$base" "$usb" "$voice" "$archive" "$full" "$extras" "$out" "$release" <<'PY'
import io, runpy, sys, tarfile
from pathlib import Path

repo, base, usb, voice_dir, archive, full, extras, out = map(Path, sys.argv[1:9])
release = sys.argv[9]
scripts = repo / "scripts"
voice = runpy.run_path(str(scripts / "peripherals/phb110-voice-pair.py"))
mm = runpy.run_path(str(scripts / "prepare-salami-mm-boot.py"))
lab = runpy.run_path(str(scripts / "prepare-phb110-lab.py"))
cpio = runpy.run_path(str(scripts / "phb110-initramfs.py"))
once, sha, check = mm["once"], mm["sha"], voice["check"]

root = out / "modroot/lib/modules" / release
msm = "33d830863b0b6ec0a07885f891aa92789c56ff1448b922458f5eae05c658e0fc"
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

source = (scripts / "initramfs/userdata-root.sh").read_text()
script = once(script, source[source.index("enable_userdata()"):source.index("userdata_ready()")], "")
cam_tar = (out / "camera.tar").read_bytes()
build_tag = sha(cam_tar)[:16]
(out / "build-id.txt").write_text(f"split1-camapp-{build_tag}\n")
ovhook = (scripts / "initramfs/split-server.sh.in").read_text()
ovhook = once(once(ovhook, "__SERVER_SHA__", sha(cam_tar)), "__BUILD__", build_tag)
ovhook = ovhook.replace("split1-server-", "split1-camapp-").replace("server archive", "camera archive").replace("server files", "camera files").replace("server overlay", "camera overlay").replace("server root", "camera root").replace("split1 server", "split1 camera trial")
script = once(script, source[source.index("umount /newroot\nenable_userdata"):source.index("for m in dev")], ovhook)
forbidden = ("--setrw", "enable_userdata", "install-userdata", "ext4 -o rw")
voice["need"](not any(s in script for s in forbidden), "writable camera trial")

extra = [
    (b"etc/full-modules.tar", payload),
    (b"bin/phb110-irq", (scripts / "initramfs/phb110-irq.sh").read_bytes()),
    (b"etc/server.tar", cam_tar),
    (b"bin/overlay.ko", (root / "kernel/fs/overlayfs/overlay.ko").read_bytes()),
    (b"bin/salami-trial-reset.ko", (extras / "salami-trial-reset.ko").read_bytes()),
]
staging = out / "full-guard"
(staging / "guard-handoff").write_bytes(script.encode())
cpio_data = cpio["compose"]((base / "stock.cpio").read_bytes(), out / "modules",
                            script.encode(), gadget=(usb / "usb-gadget").read_bytes())

# Replace UFS PHY with m1 build's copy.
off = 0
while off < len(cpio_data):
    hdr = cpio_data[off:off+110]
    voice["need"](hdr.startswith(b"070701"), "invalid newc")
    count, size = int(hdr[94:102], 16), int(hdr[54:62], 16)
    start = (off + 110 + count + 3) & ~3
    end = (start + size + 3) & ~3
    name = cpio_data[off+110:off+109+count]
    if name == b"bin/phy-qcom-qmp-ufs.ko":
        cpio["checked"](cpio_data[start:start+size], "024794554aec71eaf9eea3609cebd165788455227a7ffbc281d894e4618c0af6")
        phy = (root / "kernel/drivers/phy/qualcomm/phy-qcom-qmp-ufs.ko").read_bytes()
        cpio_data = cpio_data[:off+54] + b"%08x" % len(phy) + cpio_data[off+62:start] + cpio["pad"](phy) + cpio_data[end:]
        break
    off = end
else:
    raise ValueError("missing UFS PHY")

(staging / "guard.cpio").write_bytes(cpio_data)
# Check prebuilt voice input manifests against git HEAD if working tree has unrelated voice edits.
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

# 4. Build matching Image + embedded DTB (layered on k1, appending all 4 cameras + 3 VCMs).
unshare --mount --propagation private bash -euo pipefail -s -- \
    "$repo" "$work" "$base" "$guard" "$usb" "$full" "$k1" "$out" <<'IMG'
repo=$1 work=$2 base=$3 guard=$4 usb=$5 full=$6 k1=$7 out=$8
py=$repo/scripts/peripherals/phb110-voice-pair.py
mount --bind "$out/view" "$work"
mount --bind "$base/work/initramfs" "$work/initramfs"
mount -o remount,bind,ro "$work/initramfs"
mount --bind "$out/tmp" /tmp
for name in kernel kernel-build; do
    mkdir "$out/img-$name-"{upper,work}
    mount -t overlay overlay \
        -o "lowerdir=$k1/$name-upper:$usb/$name-upper:$guard/image-$name-upper:$base/work/$name,upperdir=$out/img-$name-upper,workdir=$out/img-$name-work" \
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
print("Verified linked built-in and appended camera+voice Salami DTBs", start, end)
FINISH
export MKBOOTIMG=$guard/tools/mkbootimg/mkbootimg.py AVBTOOL=$guard/tools/avb/avbtool.py
SALAMI_BOOT_ONLY=1 sh "$guard/tools/package-kernel.sh" "$src" "$obj" "$out/guard-trial" cam-app
grep -Fq 'boot: Successfully verified' "$out/guard-trial/evidence/avb.txt"
[[ $(stat -c %s "$out/guard-trial/boot.img") == 201326592 ]]
IMG

(cd "$out"
 sha256sum build-id.txt camera.tar full-modules.tar salami.dtb kernel.notes \
    guard-trial/{boot.img,kernel.config,Image,evidence/avb.txt} > SHA256SUMS
 sha256sum --strict --quiet -c SHA256SUMS
 grep -E 'boot\.img$' SHA256SUMS)
echo "PHB110 temporary camera-app trial image built cleanly (read-only UFS + RAM overlay)."
